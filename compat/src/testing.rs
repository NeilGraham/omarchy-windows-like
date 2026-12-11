//! What the tests share: a throwaway home with everything pointed into it,
//! and a machine that has what a test says it has.
use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};

use crate::config::Config;
use crate::layers::System;
use crate::util::{Env, TempDir};

/// FakeSystem: the commands and packages a test says are there, and a
/// "wine-9.0" from every wine.
#[derive(Default)]
pub struct FakeSystem {
    pub commands: std::collections::BTreeMap<String, String>,
    pub packages: BTreeSet<String>,
}

impl FakeSystem {
    pub fn new(commands: &[(&str, &str)], packages: &[&str]) -> FakeSystem {
        FakeSystem {
            commands: commands.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect(),
            packages: packages.iter().map(|p| p.to_string()).collect(),
        }
    }
}

impl System for FakeSystem {
    fn which(&self, name: &str) -> Option<String> {
        self.commands.get(name).cloned()
    }
    fn has_package(&self, name: &str) -> bool {
        self.packages.contains(name)
    }
    fn wine_version(&self, _binary: &str) -> String {
        "wine-9.0".into()
    }
}

/// A home of its own for a test: HOME and every OWL_ variable point into it.
pub struct Sandbox {
    pub dir: TempDir,
    pub home: PathBuf,
    pub env: Env,
}

impl Sandbox {
    pub fn new() -> Sandbox {
        let dir = TempDir::new("owl-test-").expect("a temporary folder");
        let home = dir.path().join("home");
        fs::create_dir_all(&home).unwrap();
        let mut env = Env::new();
        env.insert("HOME".into(), home.display().to_string());
        env.insert("USER".into(), "tester".into());
        env.insert("PATH".into(), std::env::var("PATH").unwrap_or_default());
        env.insert("OWL_SETTINGS".into(), home.join("settings.json").display().to_string());
        env.insert("OWL_DEFAULTS".into(), crate::config::repo().join("config/defaults.json").display().to_string());
        env.insert("OWL_COMPAT_NOTIFY".into(), "0".into());
        env.insert("OWL_COMPAT_SCALE".into(), "1".into());
        env.insert("OWL_COMPAT_THEME".into(), "dark".into());
        env.insert("OWL_SETTINGS_APP".into(), String::new());
        env.insert("XDG_CONFIG_HOME".into(), home.join(".config").display().to_string());
        Sandbox { dir, home, env }
    }

    pub fn cfg(&self) -> Config {
        Config::with_env(self.env.clone(), "")
    }

    pub fn path(&self, rel: &str) -> PathBuf {
        self.home.join(rel)
    }

    pub fn write(&self, rel: &str, text: &str) -> PathBuf {
        let p = self.path(rel);
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(&p, text).unwrap();
        p
    }
}

impl Default for Sandbox {
    fn default() -> Self {
        Self::new()
    }
}

pub fn touch(path: &Path) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    fs::write(path, b"").unwrap();
}
