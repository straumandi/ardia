use crate::platform_copy::Platform;
use crate::window::{FLATPAK_ID_ENV, sandbox_app_id};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoginCheck {
    SaveKit,
    ShowCode,
    ShowWords,
    UnlockPasswords,
    ExportPasswords,
    ShowCard,
}

impl LoginCheck {
    pub fn flatpak_note_in(self, flatpak_id: Option<&str>) -> Option<&'static str> {
        sandbox_app_id(flatpak_id).map(|_| match self {
            LoginCheck::SaveKit => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t save your Recovery Kit. Use the .deb or AppImage instead."
            }
            LoginCheck::ShowCode => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t show the code. Use the .deb or AppImage instead."
            }
            LoginCheck::ShowWords => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t show the words. Use the .deb or AppImage instead."
            }
            LoginCheck::UnlockPasswords => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t unlock your passwords. Use the .deb or AppImage instead."
            }
            LoginCheck::ExportPasswords => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t export your passwords. Use the .deb or AppImage instead."
            }
            LoginCheck::ShowCard => {
                "Ardia can’t ask for your login password in the Flatpak, so it can’t show the card number. Use the .deb or AppImage instead."
            }
        })
    }

    pub fn flatpak_note(self) -> Option<&'static str> {
        self.flatpak_note_in(std::env::var(FLATPAK_ID_ENV).ok().as_deref())
    }
}

pub fn code_hidden() -> &'static str {
    LoginCheck::ShowCode.flatpak_note().unwrap_or(
        "The code wasn’t shown. Check that device authentication is available, then try Show Code again.",
    )
}

pub fn words_hidden() -> &'static str {
    LoginCheck::ShowWords.flatpak_note().unwrap_or(
        "The words weren’t shown. Check that device authentication is available, then try Show Words again.",
    )
}

pub const fn passwords_locked_detail(platform: Platform) -> &'static str {
    match platform {
        Platform::Mac => "Unlock with Touch ID or your login password to see them.",
        Platform::Windows => "Unlock with Windows Hello or your Windows password to see them.",
        Platform::Linux => "Unlock with your login password to see them.",
    }
}
