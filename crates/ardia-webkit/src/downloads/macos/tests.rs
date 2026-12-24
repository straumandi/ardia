use super::*;

#[test]
fn download_errors_use_only_known_domains_and_codes() {
    use DownloadFailureReason::*;
    for (errno, reason) in [
        (libc::EACCES, AccessDenied),
        (libc::ENOSPC, DiskFull),
        (libc::ENAMETOOLONG, PathTooLong),
        (libc::EFBIG, FileTooLarge),
    ] {
        assert_eq!(
            file_failure(&std::io::Error::from_raw_os_error(errno)),
            Some(reason)
        );
    }
    assert_eq!(
        failure_phase("NSPOSIXErrorDomain", libc::ENOSPC as isize),
        Phase::Failed(Some(DiskFull))
    );
    assert_eq!(
        failure_phase("NSCocoaErrorDomain", 513),
        Phase::Failed(Some(AccessDenied))
    );
    assert_eq!(
        failure_phase("NSURLErrorDomain", -1009),
        Phase::Failed(Some(Network))
    );
    assert_eq!(failure_phase("NSURLErrorDomain", -999), Phase::Cancelled);
    assert_eq!(failure_phase("other", -1009), Phase::Failed(None));
}

#[test]
fn background_progress_changes_coalesce_into_one_tick_and_rearm_after_each_tick() {
    use std::sync::Arc;
    use std::sync::mpsc;
    let latch = Arc::new(TickLatch::new());
    let (round, rounds) = mpsc::channel::<()>();
    let (dispatched, dispatches) = mpsc::channel::<usize>();
    let background = Arc::clone(&latch);
    let observer = std::thread::spawn(move || {
        for () in rounds {
            let queued = (0..5).filter(|_| background.arm()).count();
            if dispatched.send(queued).is_err() {
                return;
            }
        }
    });
    for _ in 0..3 {
        round.send(()).unwrap();
        assert_eq!(dispatches.recv().unwrap(), 1);
        latch.release();
    }
    drop(round);
    observer.join().unwrap();
}

#[test]
fn native_classes_match_their_protocols() {
    use objc2::ClassType as _;
    crate::platform::native_audit::assert_signatures(
        DownloadDelegate::class(),
        &[
            (
                "download:decideDestinationUsingResponse:suggestedFilename:completionHandler:",
                "v@:@@@@?",
            ),
            ("downloadDidFinish:", "v@:@"),
            ("download:didFailWithError:resumeData:", "v@:@@@"),
            (
                "observeValueForKeyPath:ofObject:change:context:",
                "v@:@@@^v",
            ),
        ],
    );
}

#[test]
fn a_download_destination_is_never_answered_off_the_main_thread_and_is_cancelled_at_quit() {
    use std::cell::RefCell;
    use std::rc::Rc;
    type Answered = Rc<RefCell<Vec<(Option<PathBuf>, bool)>>>;
    let got: Answered = Rc::new(RefCell::new(Vec::new()));
    let waiting = |got: &Answered| {
        let seen = Rc::clone(got);
        Destination {
            accept: Box::new(move |target, replacing| seen.borrow_mut().push((target, replacing))),
            fallback: PathBuf::from("/tmp"),
            name: "f.zip".into(),
        }
    };
    let id = park_destination(waiting(&got)).unwrap();
    give_destination(id, Some(PathBuf::from("/tmp/x")), true);
    assert!(
        got.borrow().is_empty(),
        "a test thread isn't the main thread, so the answer waits for it"
    );
    answer_waiting_destinations();
    assert_eq!(
        *got.borrow(),
        vec![(None, false)],
        "a waiting download is cancelled at quit"
    );
    finish_destination(id, Some(PathBuf::from("/tmp/late")), true);
    assert_eq!(
        got.borrow().len(),
        1,
        "a save panel answering after quit does nothing"
    );
    assert_eq!(park_destination(waiting(&got)), None);
    assert_eq!(
        got.borrow().last(),
        Some(&(None, false)),
        "a download asking after quit is cancelled at once"
    );
}

fn listing(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .unwrap()
        .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

#[test]
fn a_file_put_in_the_target_after_the_check_is_kept() {
    let dir = tempfile::tempdir().unwrap();
    let target = dir.path().join("a.txt");
    std::fs::write(&target, "old").unwrap();
    let chosen = identity(&target);
    let staged = dir.path().join("staged");
    std::fs::write(&staged, "download").unwrap();
    let swap_target = target.clone();
    let placed = place_checked(&staged, &target, chosen, move || {
        std::fs::remove_file(&swap_target).unwrap();
        std::fs::write(&swap_target, "saved meanwhile").unwrap();
    });
    assert_eq!(placed, Some(dir.path().join("a (1).txt")));
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "saved meanwhile");
    assert_eq!(
        std::fs::read_to_string(dir.path().join("a (1).txt")).unwrap(),
        "download"
    );
    assert!(!staged.exists());
}

#[test]
fn replacing_a_download_leaves_only_the_download_behind() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("Downloads");
    std::fs::create_dir_all(&folder).unwrap();
    let target = folder.join("a.txt");
    std::fs::write(&target, "old").unwrap();
    let chosen = identity(&target);
    let staging = folder.join(".ardia-download-s32");
    std::fs::create_dir_all(&staging).unwrap();
    let staged = staging.join("a.txt");
    std::fs::write(&staged, "download").unwrap();
    let placed = settle_staged(&staging, &staged, &target, chosen, || {});
    assert_eq!(placed.unwrap(), target);
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "download");
    assert_eq!(listing(&folder), ["a.txt"]);
}

#[test]
fn a_file_saved_meanwhile_is_kept_beside_the_download_without_staging_leftovers() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("Downloads");
    std::fs::create_dir_all(&folder).unwrap();
    let target = folder.join("a.txt");
    std::fs::write(&target, "old").unwrap();
    let chosen = identity(&target);
    let staging = folder.join(".ardia-download-s33");
    std::fs::create_dir_all(&staging).unwrap();
    let staged = staging.join("a.txt");
    std::fs::write(&staged, "download").unwrap();
    let swap_target = target.clone();
    let placed = settle_staged(&staging, &staged, &target, chosen, move || {
        std::fs::remove_file(&swap_target).unwrap();
        std::fs::write(&swap_target, "saved meanwhile").unwrap();
    });
    assert_eq!(placed.unwrap(), folder.join("a (1).txt"));
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "saved meanwhile");
    assert_eq!(
        std::fs::read_to_string(folder.join("a (1).txt")).unwrap(),
        "download"
    );
    assert_eq!(listing(&folder), ["a (1).txt", "a.txt"]);
}

#[test]
fn a_symlink_put_in_the_target_is_never_replaced_or_followed() {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("Downloads");
    std::fs::create_dir_all(&folder).unwrap();
    let elsewhere = dir.path().join("elsewhere.txt");
    std::fs::write(&elsewhere, "unrelated").unwrap();
    let target = folder.join("a.txt");
    std::fs::write(&target, "old").unwrap();
    let chosen = identity(&target);
    let staged = folder.join("staged");
    std::fs::write(&staged, "download").unwrap();
    let swap_target = target.clone();
    let link_to = elsewhere.clone();
    let placed = place_checked(&staged, &target, chosen, move || {
        std::fs::remove_file(&swap_target).unwrap();
        std::os::unix::fs::symlink(&link_to, &swap_target).unwrap();
    });
    assert_eq!(placed, Some(folder.join("a (1).txt")));
    assert!(
        std::fs::symlink_metadata(&target)
            .unwrap()
            .file_type()
            .is_symlink()
    );
    assert_eq!(std::fs::read_link(&target).unwrap(), elsewhere);
    assert_eq!(std::fs::read_to_string(&elsewhere).unwrap(), "unrelated");
    assert_eq!(
        std::fs::read_to_string(folder.join("a (1).txt")).unwrap(),
        "download"
    );
}

#[test]
fn readers_never_find_a_download_missing_while_it_is_replaced() {
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

    struct StopOnDrop<'a>(&'a AtomicBool);
    impl Drop for StopOnDrop<'_> {
        fn drop(&mut self) {
            self.0.store(false, Ordering::Release);
        }
    }

    let dir = tempfile::tempdir().unwrap();
    let target = dir.path().join("a.txt");
    std::fs::write(&target, "0").unwrap();
    let replacing = AtomicBool::new(true);
    let missing = AtomicUsize::new(0);
    let looked = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        let stop_readers = StopOnDrop(&replacing);
        let readers: Vec<_> = (0..8)
            .map(|_| {
                scope.spawn(|| {
                    while replacing.load(Ordering::Acquire) {
                        match std::fs::symlink_metadata(&target) {
                            Ok(_) => {}
                            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                                missing.fetch_add(1, Ordering::Relaxed);
                            }
                            Err(error) => panic!("reading the download failed: {error}"),
                        }
                        looked.fetch_add(1, Ordering::Relaxed);
                    }
                })
            })
            .collect();
        for round in 0..16384 {
            let staged = dir.path().join(format!("staged-{round}"));
            std::fs::write(&staged, round.to_string()).unwrap();
            assert_eq!(
                place(&staged, &target, identity(&target)),
                Some(target.clone())
            );
        }
        drop(stop_readers);
        for reader in readers {
            reader.join().unwrap();
        }
    });
    assert!(looked.into_inner() > 0);
    assert_eq!(
        missing.into_inner(),
        0,
        "a reader found the download missing while it was replaced"
    );
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "16383");
    assert_eq!(listing(dir.path()), ["a.txt"]);
}

#[test]
fn a_confirmed_replace_overwrites_the_chosen_file() {
    let dir = tempfile::tempdir().unwrap();
    let target = dir.path().join("a.txt");
    std::fs::write(&target, "old").unwrap();
    let chosen = identity(&target);
    assert!(chosen.is_some());
    let staged = dir.path().join("staged");
    std::fs::write(&staged, "new").unwrap();
    assert_eq!(place(&staged, &target, chosen), Some(target.clone()));
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "new");
    assert!(!dir.path().join("a (1).txt").exists());

    let again = dir.path().join("again");
    std::fs::write(&again, "newer").unwrap();
    std::fs::remove_file(&target).unwrap();
    std::fs::write(&target, "someone else's").unwrap();
    let other = dir.path().join("other");
    std::fs::write(&other, "x").unwrap();
    let swapped = identity(&other);
    assert_eq!(
        place(&again, &target, swapped),
        Some(dir.path().join("a (1).txt"))
    );
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "someone else's");
    assert_eq!(
        place(&other, &target, None),
        Some(dir.path().join("a (2).txt"))
    );
}

struct Staged {
    dir: tempfile::TempDir,
    folder: PathBuf,
    staging: PathBuf,
    file: PathBuf,
}

const WHOLE: &str = "the whole download";

fn staged(name: &str) -> Staged {
    let dir = tempfile::tempdir().unwrap();
    let folder = dir.path().join("Chosen");
    let staging = folder.join(".ardia-download-1A2B3C4D-5E6F");
    std::fs::create_dir_all(&staging).unwrap();
    let file = staging.join(name);
    std::fs::write(&file, WHOLE).unwrap();
    Staged {
        dir,
        folder,
        staging,
        file,
    }
}

fn close(folder: &Path, closed: bool) {
    use std::os::unix::fs::PermissionsExt as _;
    let mode = if closed { 0o500 } else { 0o700 };
    std::fs::set_permissions(folder, std::fs::Permissions::from_mode(mode)).unwrap();
}

#[test]
fn a_download_that_cannot_be_moved_keeps_every_byte() {
    let s = staged("a.txt");
    close(&s.folder, true);
    let placed = settle_staged(&s.staging, &s.file, &s.folder.join("a.txt"), None, || {});
    let kept = std::fs::read_to_string(&s.file);
    close(&s.folder, false);
    assert_eq!(
        placed.unwrap_err().kind(),
        std::io::ErrorKind::PermissionDenied
    );
    assert_eq!(kept.unwrap(), WHOLE);
}

#[test]
fn a_download_whose_folder_is_closed_lands_in_the_usual_folder() {
    let s = staged("a.txt");
    let usual = s.dir.path().join("Downloads");
    std::fs::create_dir_all(&usual).unwrap();
    std::fs::write(usual.join("a.txt"), "already there").unwrap();
    close(&s.folder, true);
    let failed = settle_staged(&s.staging, &s.file, &s.folder.join("a.txt"), None, || {});
    let saved = rescue_staged(&s.staging, &s.file, &usual);
    close(&s.folder, false);
    assert!(failed.is_err());
    assert_eq!(saved.unwrap(), usual.join("a (1).txt"));
    assert_eq!(
        std::fs::read_to_string(usual.join("a (1).txt")).unwrap(),
        WHOLE
    );
    assert_eq!(
        std::fs::read_to_string(usual.join("a.txt")).unwrap(),
        "already there"
    );
    assert_eq!(listing(&usual), ["a (1).txt", "a.txt"]);
}

#[test]
fn a_download_no_folder_takes_stays_where_it_is() {
    let s = staged("a.txt");
    let missing = s.dir.path().join("missing");
    let closed = s.dir.path().join("closed");
    std::fs::create_dir_all(&closed).unwrap();
    close(&closed, true);
    for usual in [&missing, &closed] {
        assert!(rescue_staged(&s.staging, &s.file, usual).is_err());
        assert_eq!(std::fs::read_to_string(&s.file).unwrap(), WHOLE);
    }
    close(&closed, false);
    assert!(listing(&closed).is_empty());
}

#[test]
fn a_download_that_can_only_be_read_is_copied_out() {
    let s = staged("a.txt");
    let usual = s.dir.path().join("Downloads");
    std::fs::create_dir_all(&usual).unwrap();
    close(&s.staging, true);
    let saved = rescue_staged(&s.staging, &s.file, &usual);
    close(&s.staging, false);
    assert_eq!(saved.unwrap(), usual.join("a.txt"));
    assert_eq!(
        std::fs::read_to_string(usual.join("a.txt")).unwrap(),
        WHOLE
    );
    assert_eq!(listing(&usual), ["a.txt"]);
}

#[test]
fn a_download_lands_beside_its_folder_mates_when_every_numbered_name_is_taken() {
    let s = staged("a.txt");
    let target = s.folder.join("a.txt");
    for taken in crate::downloads::placed_candidates(&target) {
        std::fs::write(taken, "").unwrap();
    }
    let placed = settle_staged(&s.staging, &s.file, &target, None, || {}).unwrap();
    assert_eq!(placed, s.folder.join("a 1A2B3C4D.txt"));
    assert_eq!(std::fs::read_to_string(placed).unwrap(), WHOLE);
    assert!(!s.staging.exists());
}

#[test]
fn a_download_with_the_longest_name_still_lands_when_that_name_is_taken() {
    let name = format!("{}.txt", "a".repeat(251));
    let s = staged(&name);
    let target = s.folder.join(&name);
    std::fs::write(&target, "already there").unwrap();
    let placed = settle_staged(&s.staging, &s.file, &target, None, || {}).unwrap();
    assert_eq!(std::fs::read_to_string(&placed).unwrap(), WHOLE);
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "already there");
    assert_eq!(placed.extension().unwrap(), "txt");
    assert!(!s.staging.exists());
}

#[test]
fn a_copy_to_another_disk_leaves_one_file_and_a_failed_copy_leaves_the_download() {
    let s = staged("a.txt");
    let usual = s.dir.path().join("Downloads");
    assert!(copy_staged(&s.staging, &s.file, &usual.join("a.txt")).is_err());
    assert_eq!(std::fs::read_to_string(&s.file).unwrap(), WHOLE);
    std::fs::create_dir_all(&usual).unwrap();
    let saved = copy_staged(&s.staging, &s.file, &usual.join("a.txt")).unwrap();
    assert_eq!(saved, usual.join("a.txt"));
    assert_eq!(std::fs::read_to_string(saved).unwrap(), WHOLE);
    assert_eq!(listing(&usual), ["a.txt"]);
    assert!(!s.staging.exists());
}
