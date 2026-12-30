pub mod app;
pub mod components;
pub mod ipc;
pub mod pages;
pub mod state;

use leptos::prelude::*;

fn main() {
    mount_to_body(|| view! { <app::App /> });
}
