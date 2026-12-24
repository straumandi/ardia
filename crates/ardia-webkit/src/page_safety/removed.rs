use std::borrow::Cow;
use std::collections::HashSet;
use std::io::{Error, Result, Write as _};
use std::path::Path;
use std::sync::Arc;

use ardia_state::history::page_key;
use base64::{Engine as _, engine::general_purpose::STANDARD};
use objc2::rc::{Allocated, autoreleasepool};
use objc2::runtime::AnyClass;
use objc2_foundation::{
    NSData, NSMutableArray, NSMutableDictionary, NSPropertyListFormat,
    NSPropertyListMutabilityOptions, NSPropertyListSerialization, ns_string,
};
use objc2_web_kit::WKBackForwardListItem;

use super::*;

const STATE_HEADER_BYTES: usize = 4;
const NOTE_PLACE: &str = "globalThis.ardiaPlace = [scrollX, scrollY]; null";
const RETURN_TO_PLACE: &str =
    "scrollTo({ left: ardiaPlace[0], top: ardiaPlace[1], behavior: \"instant\" }); null";

#[derive(Default)]
pub(super) struct RemovedPages {
    urls: Vec<String>,
    tried: Option<(usize, usize)>,
}

pub(super) struct RemovedBatch {
    folder: PathBuf,
    gone: Arc<[String]>,
    failed: bool,
}

impl HistoryBacklog {
    pub(super) fn end_removal(&mut self, folder: &Path, gone: &Arc<[String]>, cleaned: bool) {
        if cleaned {
            self.forget_failed_removals(folder);
            self.removed_pages.retain(|b| !Arc::ptr_eq(&b.gone, gone));
        } else {
            let batches = self.removed_pages.iter_mut();
            batches
                .filter(|b| Arc::ptr_eq(&b.gone, gone))
                .for_each(|b| b.failed = true);
        }
    }

    pub(super) fn end_clear(&mut self, folder: &Path) {
        self.uncleared.remove(folder);
        self.forget_failed_removals(folder);
    }

    pub(super) fn succeeded(&self) -> bool {
        !self.snapshot_failed
            && self.uncleared.is_empty()
            && self.in_trash.is_empty()
            && !self.removed_pages.iter().any(|b| b.failed)
    }

    fn forget_failed_removals(&mut self, folder: &Path) {
        self.removed_pages
            .retain(|b| !b.failed || b.folder != folder);
    }
}

fn entries_of(gone: &[String]) -> HashSet<(&str, &str)> {
    gone.iter().map(|url| page_key(url)).collect()
}

pub(super) fn without_pages<'a>(state: &'a [u8], gone: &[String]) -> Option<Cow<'a, [u8]>> {
    if gone.is_empty() {
        return Some(Cow::Borrowed(state));
    }
    let gone = entries_of(gone);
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
            if at != shown && gone.contains(&page_key(&url)) {
                dropped.push(at);
            }
        }
        if shown >= entries.len() {
            return None;
        }
        let loading = root.objectForKey(ns_string!("ProvisionalURL"));
        let loading = loading.and_then(|url| url.downcast::<NSString>().ok());
        let loads_gone = loading.is_some_and(|url| gone.contains(&page_key(&url.to_string())));
        if dropped.is_empty() && !loads_gone {
            return Some(Cow::Borrowed(state));
        }
        if loads_gone {
            root.removeObjectForKey(ns_string!("ProvisionalURL"));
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

pub(super) fn run_removal(
    folder: PathBuf,
    gone: Arc<[String]>,
    queue: &HistoryQueue,
) -> HistoryOutcome {
    let mut all = removals_in(queue, &folder, |b| b.failed);
    all.extend_from_slice(&gone);
    let cleaned = remove_pages(&folder, &all)
        .inspect_err(|problem| {
            log::warn!("[webkit] pages removed from history are still on disk: {problem}");
        })
        .is_ok();
    HistoryOutcome::RemovalEnded(folder, gone, cleaned)
}

fn removals_in(
    queue: &HistoryQueue,
    folder: &Path,
    wanted: impl Fn(&RemovedBatch) -> bool,
) -> Vec<String> {
    let backlog = queue.backlog();
    let batches = backlog.removed_pages.iter();
    batches
        .filter(|b| b.folder == folder && wanted(b))
        .flat_map(|b| b.gone.iter().cloned())
        .collect()
}

pub(super) fn waiting_removals(folder: &Path) -> Vec<String> {
    removals_in(history_queue(), folder, |_| true)
}

pub(super) fn delegates_in(profile: &str) -> Vec<Retained<PageDelegate>> {
    let listed = |pages: &RefCell<HashMap<TabId, Page>>| -> Vec<Retained<PageDelegate>> {
        pages
            .borrow()
            .values()
            .filter(|page| *page.delegate.ivars().profile.borrow() == profile)
            .map(|page| page.delegate.clone())
            .collect()
    };
    let mut delegates = PAGES.with(listed);
    delegates.extend(RETIRING.with(listed));
    delegates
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
        with_safety(&delegate, |s| s.removed_pages.urls.extend_from_slice(gone));
        drop_removed_pages(&delegate);
    }
    let gone: Arc<[String]> = gone.into();
    let queue = history_queue();
    queue.backlog().removed_pages.push(RemovedBatch {
        folder: folder.clone(),
        gone: gone.clone(),
        failed: false,
    });
    queue_history(HistoryJob::RemovePages(folder, gone, queue.clone()));
}

fn removed_from(delegate: &PageDelegate) -> Vec<String> {
    known_safety(delegate, |s| s.removed_pages.urls.clone()).unwrap_or_default()
}

pub(super) fn kept_state(delegate: &PageDelegate, state: &[u8]) -> Option<Vec<u8>> {
    without_pages(state, &removed_from(delegate)).map(Cow::into_owned)
}

pub(super) fn kept_history(delegate: &PageDelegate, web: &WKWebView) -> Option<(String, Vec<u8>)> {
    let (url, state) = live_history(web)?;
    Some((url, kept_state(delegate, &state)?))
}

pub(super) fn removals_wait(delegate: &PageDelegate) -> bool {
    known_safety(delegate, |s| !s.removed_pages.urls.is_empty()).unwrap_or(false)
}

pub(super) struct KeptItems {
    pub(super) behind: Vec<Retained<WKBackForwardListItem>>,
    pub(super) ahead: Vec<Retained<WKBackForwardListItem>>,
}

pub(super) fn kept_items(delegate: &PageDelegate, web: &WKWebView) -> KeptItems {
    let gone = removed_from(delegate);
    let gone = entries_of(&gone);
    let kept = |item: &Retained<WKBackForwardListItem>| !gone.contains(&page_key(&item_url(item)));
    let list = unsafe { web.backForwardList() };
    let (behind, ahead) = unsafe { (list.backList(), list.forwardList()) };
    KeptItems {
        behind: behind.iter().filter(kept).collect(),
        ahead: ahead.iter().filter(kept).collect(),
    }
}

pub(super) fn hide_removed_steps(
    delegate: &PageDelegate,
    web: &WKWebView,
    nav: &mut WebKitNavigation,
) {
    if removals_wait(delegate) {
        let kept = kept_items(delegate, web);
        nav.can_go_back = !kept.behind.is_empty();
        nav.can_go_forward = !kept.ahead.is_empty();
    }
}

fn shows_current_item(delegate: &PageDelegate, web: &WKWebView) -> bool {
    let ivars = delegate.ivars();
    let item = unsafe { web.backForwardList().currentItem() };
    let shown = shown_address(web).and_then(|url| url.absoluteString());
    ivars.committed_document.get() > 0
        && !ivars.process_gone.get()
        && item
            .zip(shown)
            .is_some_and(|(item, shown)| item_url(&item) == shown.to_string())
}

pub(super) fn drop_removed_pages(delegate: &PageDelegate) {
    let Some(web) = delegate.web().filter(|_| removals_wait(delegate)) else {
        return;
    };
    let first_load = &delegate.ivars().first_load;
    if still_loading(&web)
        || first_load.waiting()
        || first_load.holding_page()
        || !shows_current_item(delegate, &web)
        || !can_relist(&web)
    {
        return;
    }
    let shown = current_item(&web);
    let gone = removed_from(delegate);
    let attempt = Some((shown, gone.len()));
    let tried = with_safety(delegate, |s| {
        std::mem::replace(&mut s.removed_pages.tried, attempt)
    });
    if tried == attempt {
        return;
    }
    let Some((_, state)) = live_history(&web) else {
        return;
    };
    let Some(kept) = without_pages(&state, &gone) else {
        return;
    };
    let changed = matches!(kept, Cow::Owned(_));
    if changed {
        if !relist(&web, &kept) {
            return;
        }
        run_in_page(&web, NOTE_PLACE);
        stay_on_current_item(&web);
        run_in_page(&web, RETURN_TO_PLACE);
    }
    let relisted = current_item(&web);
    with_safety(delegate, |s| {
        s.removed_pages = RemovedPages::default();
        for popup in s.popups.iter_mut().filter(|popup| popup.item == shown) {
            popup.item = relisted;
        }
    });
    if changed {
        save_history_sync(delegate);
        delegate.queue_navigation();
    }
}

fn run_in_page(web: &WKWebView, script: &str) {
    let Some(mtm) = MainThreadMarker::new() else {
        return;
    };
    unsafe {
        let world = WKContentWorld::worldWithName(ns_string!("ardia"), mtm);
        web.evaluateJavaScript_inFrame_inContentWorld_completionHandler(
            &ns(script),
            None,
            &world,
            None,
        );
    }
}

fn stay_on_current_item(web: &WKWebView) {
    if let Some(item) = unsafe { web.backForwardList().currentItem() } {
        unsafe { web.goToBackForwardListItem(&item) };
    }
}

fn can_relist(web: &WKWebView) -> bool {
    let reads = AnyClass::get(c"_WKSessionState").is_some_and(|class| unsafe {
        msg_send![class, instancesRespondToSelector: sel!(initWithData:)]
    });
    reads
        && responds(web, sel!(interactionState))
        && responds(web, sel!(_restoreSessionState:andNavigate:))
}

fn relist(web: &WKWebView, state: &[u8]) -> bool {
    let Some(class) = AnyClass::get(c"_WKSessionState") else {
        return false;
    };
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
