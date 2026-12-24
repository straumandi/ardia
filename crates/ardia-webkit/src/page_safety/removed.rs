use std::borrow::Cow;
use std::io::{Error, Result, Write as _};
use std::path::Path;
use std::sync::Arc;

use ardia_state::history::same_entry;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use objc2::rc::{Allocated, autoreleasepool};
use objc2::runtime::AnyClass;
use objc2_foundation::{
    NSData, NSMutableArray, NSMutableDictionary, NSPropertyListFormat,
    NSPropertyListMutabilityOptions, NSPropertyListSerialization, ns_string,
};

use super::*;

const STATE_HEADER_BYTES: usize = 4;

pub(super) fn without_pages<'a>(state: &'a [u8], gone: &[String]) -> Option<Cow<'a, [u8]>> {
    if gone.is_empty() {
        return Some(Cow::Borrowed(state));
    }
    autoreleasepool(|_| {
        let (header, list) = state.split_at_checked(STATE_HEADER_BYTES)?;
        let root = unsafe {
            NSPropertyListSerialization::propertyListWithData_options_format_error(
                &NSData::with_bytes(list),
                NSPropertyListMutabilityOptions::MutableContainers,
                std::ptr::null_mut(),
            )
        };
        let root = root.ok()?.downcast::<NSMutableDictionary>().ok()?;
        let history = root.objectForKey(ns_string!("SessionHistory"))?;
        let history = history.downcast::<NSMutableDictionary>().ok()?;
        let entries = history.objectForKey(ns_string!("SessionHistoryEntries"))?;
        let entries = entries.downcast::<NSMutableArray>().ok()?;
        let shown = history.objectForKey(ns_string!("SessionHistoryCurrentIndex"))?;
        let shown = shown.downcast::<NSNumber>().ok()?.as_usize();
        let mut dropped = Vec::new();
        for at in 0..entries.len() {
            let entry = entries.objectAtIndex(at).downcast::<NSDictionary>().ok()?;
            let url = entry.objectForKey(ns_string!("SessionHistoryEntryURL"))?;
            let url = url.downcast::<NSString>().ok()?.to_string();
            if at != shown && gone.iter().any(|gone| same_entry(&url, gone)) {
                dropped.push(at);
            }
        }
        if shown >= entries.len() {
            return None;
        }
        if dropped.is_empty() {
            return Some(Cow::Borrowed(state));
        }
        for at in dropped.iter().rev() {
            entries.removeObjectAtIndex(*at);
        }
        let before = dropped.iter().filter(|at| **at < shown).count();
        let key = ProtocolObject::from_ref(ns_string!("SessionHistoryCurrentIndex"));
        unsafe { history.setObject_forKey(&NSNumber::new_usize(shown - before), key) };
        let list = unsafe {
            NSPropertyListSerialization::dataWithPropertyList_format_options_error(
                &root,
                NSPropertyListFormat::BinaryFormat_v1_0,
                0,
            )
        };
        Some(Cow::Owned([header, &list.ok()?.to_vec()].concat()))
    })
}

fn rewrite_file(own: &Folder, file: &str, gone: &[String]) -> Option<()> {
    let data = own.read_bounded(file, MAX_COPIED_HISTORY_BYTES).ok()??;
    let mut saved = serde_json::from_slice::<serde_json::Value>(&data).ok()?;
    let state = STANDARD.decode(saved.get("state")?.as_str()?).ok()?;
    let Cow::Owned(kept) = without_pages(&state, gone)? else {
        return Some(());
    };
    saved["state"] = STANDARD.encode(kept).into();
    let modified = own.regular_modified(file).ok()??;
    let partial = format!("{file}.partial");
    own.remove(&partial);
    let published = own.append(&partial).and_then(|mut staged| {
        staged.write_all(&serde_json::to_vec(&saved)?)?;
        staged.set_modified(modified)?;
        own.rename(&partial, file)
    });
    if published.is_err() {
        own.remove(&partial);
    }
    published.ok()
}

fn remove_pages(folder: &Path, gone: &[String]) -> Result<()> {
    let Some((parent, name)) = history_parent(folder, false)? else {
        return Ok(());
    };
    if parent.entry(&name)?.is_none() {
        return Ok(());
    }
    let own = parent.folder_at(&name)?;
    let mut left = Ok(());
    for file in own.all_names()? {
        if rewrite_file(&own, &file, gone).is_none() {
            own.remove(&file);
            if own.entry(&file)?.is_some() {
                left = Err(Error::other("a tab history file stayed"));
            }
        }
    }
    left
}

pub(super) fn run_removal(folder: PathBuf, gone: Arc<[String]>) -> HistoryOutcome {
    match remove_pages(&folder, &gone) {
        Ok(()) => HistoryOutcome::PagesRemoved(gone),
        Err(problem) => {
            log::warn!("[webkit] pages removed from history are still on disk: {problem}");
            HistoryOutcome::StillOnDisk(folder)
        }
    }
}

pub(super) fn waiting_removals(folder: &Path) -> Vec<String> {
    let backlog = history_queue().backlog();
    let waiting = backlog.removed_pages.iter().filter(|(of, _)| of == folder);
    waiting.flat_map(|(_, gone)| gone.iter().cloned()).collect()
}

pub(super) fn delegates_in(profile: &str) -> Vec<Retained<PageDelegate>> {
    PAGES.with(|pages| {
        pages
            .borrow()
            .values()
            .filter(|page| *page.delegate.ivars().profile.borrow() == profile)
            .map(|page| page.delegate.clone())
            .collect()
    })
}

pub fn forget_history_pages(profile: &str, gone: &[String]) {
    let Some(folder) = history_folder(profile).filter(|_| !profile.contains('@')) else {
        return;
    };
    if gone.is_empty() {
        return;
    }
    COPIED_HISTORY.with(|copies| {
        copies.borrow_mut().retain(|_, copied| {
            if copied.profile != profile {
                return true;
            }
            let kept = without_pages(&copied.state, gone).map(Cow::into_owned);
            kept.map(|kept| copied.state = kept).is_some()
        });
    });
    for delegate in delegates_in(profile) {
        with_safety(&delegate, |s| s.removed_pages.extend_from_slice(gone));
        drop_removed_pages(&delegate);
    }
    let gone: Arc<[String]> = gone.into();
    let waiting = (folder.clone(), gone.clone());
    history_queue().backlog().removed_pages.push(waiting);
    queue_history(HistoryJob::RemovePages(folder, gone));
}

pub(super) fn kept_history(delegate: &PageDelegate, web: &WKWebView) -> Option<(String, Vec<u8>)> {
    let gone = known_safety(delegate, |s| s.removed_pages.clone())?;
    let (url, state) = live_history(web)?;
    Some((url, without_pages(&state, &gone)?.into_owned()))
}

pub(super) fn drop_removed_pages(delegate: &PageDelegate) {
    let gone = known_safety(delegate, |s| s.removed_pages.clone()).unwrap_or_default();
    let Some(web) = delegate.web().filter(|_| !gone.is_empty()) else {
        return;
    };
    let first_load = &delegate.ivars().first_load;
    if still_loading(&web) || first_load.waiting() || first_load.holding_page() {
        return;
    }
    let shown = current_item(&web);
    let listed = live_history(&web);
    let kept = listed
        .as_ref()
        .map(|(_, state)| without_pages(state, &gone));
    let changed = match kept {
        None | Some(Some(Cow::Borrowed(_))) => false,
        Some(Some(Cow::Owned(kept))) if relist(&web, &kept) => true,
        Some(_) => return,
    };
    let relisted = current_item(&web);
    with_safety(delegate, |s| {
        s.removed_pages.clear();
        for popup in s.popups.iter_mut().filter(|popup| popup.item == shown) {
            popup.item = relisted;
        }
    });
    if changed {
        save_history_sync(delegate);
        delegate.queue_navigation();
    }
}

fn relist(web: &WKWebView, state: &[u8]) -> bool {
    let Some(class) = AnyClass::get(c"_WKSessionState") else {
        return false;
    };
    let reads: bool = unsafe { msg_send![class, instancesRespondToSelector: sel!(initWithData:)] };
    if !reads || !responds(web, sel!(_restoreSessionState:andNavigate:)) {
        return false;
    }
    let data = NSData::with_bytes(state);
    unsafe {
        let made: Allocated<AnyObject> = msg_send![class, alloc];
        let session: Option<Retained<AnyObject>> = msg_send![made, initWithData: &*data];
        let Some(session) = session else {
            return false;
        };
        let _: Option<Retained<WKNavigation>> =
            msg_send![web, _restoreSessionState: &*session, andNavigate: false];
    }
    true
}
