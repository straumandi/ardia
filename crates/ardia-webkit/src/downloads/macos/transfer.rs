use std::path::PathBuf;

use objc2::Message as _;

use super::{
    AnyObject, Instant, NSString, NSURL, Phase, RcBlock, Retained, Weak, attach, detach,
    downloads_folder, drop_staging, failure_phase, file_failure, key_of, mark_downloaded, msg_send,
    report, rescue_staged, resume_host, same, settle_staged, with_item,
};
use crate::downloads::{ResumeSource, ResumeStep, pause_settled, resume_source, resume_step};

pub(super) fn did_finish(download: &AnyObject) {
    let Some(key) = key_of(download) else {
        return;
    };
    detach(&key);
    let snapshot = with_item(&key, |item| {
        (
            item.staging_file(),
            item.staging.clone(),
            item.final_path.clone(),
            item.replaces,
            item.url.clone(),
            item.referrer.clone(),
            item.private,
        )
    });
    if let Some((Some(file), Some(staging), Some(final_path), replaces, url, referrer, private)) =
        snapshot
    {
        mark_downloaded(&file, &url, referrer.as_deref(), private);
        match settle_staged(&staging, &file, &final_path, replaces, || {}) {
            Ok(placed) => landed(&key, Ok(placed)),
            Err(error) => rescue(key, staging, file, error, private),
        }
    } else {
        with_item(&key, |item| item.phase = Phase::Failed(None));
        report(&key);
    }
}

fn rescue(key: String, staging: PathBuf, file: PathBuf, error: std::io::Error, private: bool) {
    with_item(&key, |item| {
        item.phase = Phase::Running;
        item.resume_queued = false;
    });
    let usual = downloads_folder();
    let carried = crate::counted::carried();
    std::thread::spawn(move || {
        let _counting = carried.enter();
        let moved = rescue_staged(&staging, &file, &usual);
        ardia_telemetry::counts::count(if moved.is_ok() {
            "webkit_downloads_moved_to_the_usual_folder"
        } else {
            "webkit_downloads_no_folder_took"
        });
        let stays = !private && file.is_file();
        let saved = moved.or_else(|_| if stays { Ok(file) } else { Err(error) });
        crate::counted::main_queue::later_under(
            crate::counted::token(),
            std::time::Duration::ZERO,
            move || landed(&key, saved),
        );
    });
}

fn landed(key: &str, placed: std::io::Result<PathBuf>) {
    let (cancelled, private) =
        with_item(key, |item| (item.phase == Phase::Cancelled, item.private)).unwrap_or_default();
    if cancelled || (private && placed.is_err()) {
        drop_staging(key);
    }
    if cancelled {
        if let Ok(placed) = placed {
            let _ = std::fs::remove_file(placed);
        }
        return;
    }
    let marks = with_item(key, |item| {
        item.staging = None;
        match &placed {
            Ok(placed) => {
                item.path = placed.to_string_lossy().into_owned();
                item.filename = placed
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default();
                item.phase = Phase::Finished;
                if let Ok(meta) = std::fs::metadata(placed) {
                    item.received = meta.len() as i64;
                    item.total = meta.len() as i64;
                }
            }
            Err(error) => item.phase = Phase::Failed(file_failure(error)),
        }
        (item.url.clone(), item.referrer.clone(), item.private)
    });
    if let (Ok(placed), Some((url, referrer, private))) = (&placed, marks) {
        mark_downloaded(placed, &url, referrer.as_deref(), private);
    }
    report(key);
}

pub(super) fn did_fail(download: &AnyObject, error: &AnyObject, resume: Option<&AnyObject>) {
    let Some(key) = key_of(download) else {
        return;
    };
    detach(&key);
    let domain: Retained<NSString> = unsafe { msg_send![error, domain] };
    let code: isize = unsafe { msg_send![error, code] };
    let (drop, resume_now) = with_item(&key, |item| match item.phase {
        Phase::Pausing | Phase::Paused => {
            if let Some(resume) = resume {
                item.resume_data = Some(resume.retain());
            }
            item.phase = Phase::Paused;
            (false, std::mem::take(&mut item.resume_queued))
        }
        Phase::Finished | Phase::Failed(_) | Phase::Cancelled => (false, false),
        Phase::Running | Phase::Resuming => {
            item.phase = failure_phase(&domain.to_string(), code);
            (true, false)
        }
    })
    .unwrap_or((false, false));
    if drop {
        drop_staging(&key);
    }
    report(&key);
    if resume_now {
        command("resume", &key);
    }
}

pub fn command(action: &str, id: &str) {
    let Some(phase) = with_item(id, |item| item.phase) else {
        return;
    };
    match action {
        "cancel" => {
            if phase.is_done() {
                return;
            }
            let download = with_item(id, |item| {
                item.phase = Phase::Cancelled;
                item.resume_data = None;
                item.download.clone()
            })
            .flatten();
            detach(id);
            report(id);
            match download {
                Some(download) => {
                    let key = id.to_owned();
                    let block = RcBlock::new(move |_: *mut AnyObject| {
                        let key = key.clone();
                        drop_staging(&key);
                    });
                    unsafe {
                        let _: () = msg_send![&*download, cancel: &*block];
                    }
                }
                None => drop_staging(id),
            }
        }
        "pause" => {
            if phase != Phase::Running {
                return;
            }
            let Some(download) = with_item(id, |item| item.download.clone()).flatten() else {
                return;
            };
            with_item(id, |item| item.phase = Phase::Pausing);
            report(id);
            let key = id.to_owned();
            let paused_download = download.clone();
            let carried = crate::counted::carried();
            let block = RcBlock::new(move |data: *mut AnyObject| {
                let _counting = carried.enter();
                let settled = with_item(&key, |item| {
                    let ours = item
                        .download
                        .as_deref()
                        .is_some_and(|d| same(d, &paused_download));
                    let settled = pause_settled(item.phase, ours, item.resume_queued);
                    if settled.keeps_resume_data
                        && !data.is_null()
                        && (settled.paused || item.resume_data.is_none())
                    {
                        item.resume_data = unsafe { Retained::retain(data) };
                    }
                    if settled.paused {
                        item.phase = Phase::Paused;
                    }
                    if settled.resume {
                        item.resume_queued = false;
                    }
                    settled
                });
                let Some(settled) = settled else {
                    return;
                };
                if settled.detach {
                    detach(&key);
                }
                if settled.paused {
                    report(&key);
                }
                if settled.resume {
                    command("resume", &key);
                }
            });
            unsafe {
                let _: () = msg_send![&*download, cancel: &*block];
            }
        }
        "resume" => {
            match resume_step(phase) {
                ResumeStep::Now => {}
                ResumeStep::AfterPause => {
                    with_item(id, |item| item.resume_queued = true);
                    ardia_telemetry::counts::count("webkit_download_resumes_queued");
                    return;
                }
                ResumeStep::Ignore => return,
            }
            let Some((data, web, url, profile, private)) = with_item(id, |item| {
                (
                    item.resume_data.take(),
                    item.web.as_ref().and_then(Weak::load),
                    item.url.clone(),
                    item.profile.clone(),
                    item.private,
                )
            }) else {
                return;
            };
            let source = resume_source(data.is_some(), &url);
            let host = web.or_else(|| resume_host(&profile, private));
            let (Some(source), Some(host)) = (source, host) else {
                with_item(id, |item| item.phase = Phase::Failed(None));
                drop_staging(id);
                report(id);
                return;
            };
            with_item(id, |item| item.phase = Phase::Resuming);
            let key = id.to_owned();
            let restarted = matches!(source, ResumeSource::Restart(_));
            let carried = crate::counted::carried();
            let block = RcBlock::new(move |download: *mut AnyObject| {
                let _counting = carried.enter();
                let Some(download) = (unsafe { download.as_ref() }) else {
                    return;
                };
                let resuming =
                    with_item(&key, |item| item.phase == Phase::Resuming).unwrap_or(false);
                if !resuming {
                    unsafe {
                        let _: () = msg_send![download, cancel: std::ptr::null::<AnyObject>()];
                    }
                    return;
                }
                with_item(&key, |item| {
                    item.phase = Phase::Running;
                    if restarted {
                        item.received = 0;
                    }
                    item.sampled_at = Instant::now();
                    item.sampled_bytes = item.received;
                });
                attach(&key, download);
                report(&key);
            });
            match (source, data) {
                (ResumeSource::ResumeData, Some(data)) => unsafe {
                    let _: () = msg_send![&*host, resumeDownloadFromResumeData: &*data, completionHandler: &*block];
                },
                (ResumeSource::Restart(url), _) => {
                    let Some(target) = NSURL::URLWithString(&NSString::from_str(&url)) else {
                        with_item(id, |item| item.phase = Phase::Failed(None));
                        drop_staging(id);
                        report(id);
                        return;
                    };
                    let request = objc2_foundation::NSURLRequest::requestWithURL(&target);
                    unsafe {
                        let _: () = msg_send![&*host, startDownloadUsingRequest: &*request, completionHandler: &*block];
                    }
                }
                (ResumeSource::ResumeData, None) => {}
            }
        }
        _ => {}
    }
}
