// SPDX-License-Identifier: AGPL-3.0-or-later
//! Mortal を Godot の中で動かす GDExtension（クラス MortalBot）。
//! 中身は `core`（web/mortal-worker.js の写し）で、`gd` は Godot との糊だけ。
pub mod core;
mod gd;
pub mod mikiri;
