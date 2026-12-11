//! Running Windows programs: the runner behind `omarchy-windows-like run` and
//! `omarchy-windows-like compat`.
//!
//! Everything it touches can be pointed elsewhere, so tests and trial runs use
//! throwaway folders while the real home keeps umu's downloads:
//!
//!   OWL_SETTINGS          the settings file (~/.config/omarchy-windows-like/settings.json)
//!   OWL_DEFAULTS          the defaults file (config/defaults.json of this checkout)
//!   OWL_STATE_DIR         state: logs, journals, records (~/.local/state/omarchy-windows-like)
//!   OWL_DATA_DIR          the Windows system and its snapshots (~/.local/share/omarchy-windows-like)
//!   OWL_APPLICATIONS_DIR  where desktop entries go (~/.local/share/applications)
//!   OWL_ICONS_DIR         where icons go (~/.local/share/icons)
//!   OWL_MIMEAPPS          the file that holds the default apps (~/.config/mimeapps.list)
//!   OWL_TOOLS_DIR         downloaded Protons (~/.local/share/Steam/compatibilitytools.d)
//!   OWL_DXC_DIR           the DirectX Shader Compiler's download (<OWL_DATA_DIR>/dxc)
//!   OWL_VULKAN_DIR        DXVK's and VKD3D-Proton's downloads (<OWL_DATA_DIR>/vulkan)
//!   OWL_COMPAT_THEME      light or dark, instead of asking the desktop
//!   OWL_STEAM_DIR         Steam (~/.local/share/Steam)
//!   OWL_XDG_DESKTOP, OWL_XDG_DOCUMENTS, OWL_XDG_DOWNLOADS, OWL_XDG_MUSIC,
//!   OWL_XDG_PICTURES, OWL_XDG_VIDEOS
//!                         the user folders, instead of the ones xdg-user-dirs names
//!   OWL_COMPAT_SCALE      the display scale, instead of asking Hyprland
//!   OWL_COMPAT_NOTIFY=0   no desktop notifications (failures still go to stderr)
//!   OWL_COMPAT_LOGIN      the login name Wine uses for the profile folder
//!   OWL_SETTINGS_APP      the app that shows the "Setting up Windows" window
//!                         (windows-like-settings on PATH); set to nothing, no window
//!   OWL_REPO              the checkout, when the program is run from elsewhere
//!
//! Without the OWL_ variables, XDG_DATA_HOME, XDG_STATE_HOME and XDG_CONFIG_HOME
//! are honoured where they apply.
//!
//! The settings file can move the rest: compatibility.prefix, and
//! compatibility.folders.programs, .data, .saves, .temp (and .desktop,
//! .documents, .downloads, .music, .pictures, .videos, which win over the
//! OWL_XDG_* variables' defaults but not over the variables themselves).

pub mod util;

pub mod anticheat;
pub mod associate;
pub mod cli;
pub mod config;
pub mod dxc;
pub mod folders;
pub mod gog;
pub mod journal;
pub mod layers;
pub mod lnk;
pub mod pe;
pub mod prefix;
pub mod registry;
pub mod releases;
pub mod runner;
pub mod shortcuts;
pub mod steam;
pub mod versions;
pub mod vulkan;

#[cfg(test)]
pub mod testing;
#[cfg(test)]
mod tests_core;
#[cfg(test)]
mod tests_runner;
#[cfg(test)]
mod tests_runner2;
