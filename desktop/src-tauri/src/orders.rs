//! The Orders workspace: the restaurant host's kitchen board (the rebuilt
//! eatsbot's `/board`) in a webview of its own, laid over the Orders tile.
//! It is a separate page from Operations (the co-op task host) and from
//! Dispatch: its own origin, cookie session, board pairing and authority.
//! The webview code is Operations' (`operations.rs`), under another label;
//! this page too gets no IPC.
//!
//! The URL is `ordersUrl` in config.json. There is no default: the restaurant
//! host is not the task host. Plain HTTP only on loopback, navigation stays
//! on its origin, new windows are refused.

use crate::operations::{checked_url, hide, reload, show, status, Status};
use tauri::{AppHandle, Url};

pub const LABEL: &str = "orders";

pub fn configured(settings: &crate::settings::Settings) -> Result<Url, String> {
    let raw = settings
        .orders_url
        .as_deref()
        .ok_or("Orders is not configured. Set ordersUrl in config.json to the restaurant host's kitchen board.")?;
    checked_url(raw, "Set ordersUrl to the restaurant host's kitchen board, e.g. https://orders.example.org/board (plain http only on localhost).")
}

#[tauri::command]
pub fn orders_status() -> Status {
    status(configured)
}

#[tauri::command]
pub async fn orders_place(app: AppHandle, x: f64, y: f64, w: f64, h: f64) -> Result<(), String> {
    show(&app, LABEL, configured, (x, y, w, h)).await
}

#[tauri::command]
pub async fn orders_hide(app: AppHandle) -> Result<(), String> {
    hide(&app, LABEL).await
}

#[tauri::command]
pub async fn orders_reload(app: AppHandle) -> Result<(), String> {
    reload(&app, LABEL).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_its_own_setting_configures_it() {
        let mut s = crate::settings::Settings::default();
        assert!(configured(&s).is_err());
        // Neither the task host nor Dispatch is the restaurant host.
        s.operations_url = Some("https://tasks.example.org/operations".into());
        s.dispatch = Some(crate::settings::Dispatch {
            api: "http://localhost:4000".into(),
            auth: "http://127.0.0.1:4001/".into(),
            provider: "dispatcher".into(),
        });
        assert!(configured(&s).is_err());
        s.orders_url = Some("https://orders.example.org/board".into());
        assert_eq!(configured(&s).unwrap().as_str(), "https://orders.example.org/board");
    }

    #[test]
    fn its_address_is_checked_like_operations() {
        let mut s = crate::settings::Settings::default();
        for bad in ["http://orders.example.org/board", "https://u:p@orders.example.org/board", "https://orders.example.org/board#x", "file:///etc/passwd"] {
            s.orders_url = Some(bad.into());
            let e = configured(&s).unwrap_err();
            assert!(e.contains("ordersUrl"), "{bad}: {e}");
        }
        s.orders_url = Some("http://localhost:4100/board".into());
        assert!(configured(&s).is_ok());
    }

    #[test]
    fn it_has_a_webview_of_its_own() {
        assert_ne!(LABEL, crate::operations::LABEL);
    }
}
