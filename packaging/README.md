# Packaging

omarchy-windows-like reaches users in two ways:

- **The plugin** (`omarchy plugin add …`), whose `setup` downloads the prebuilt
  parts CI publishes (`.github/workflows/prebuilt.yml`, `bin/prebuilt`) and builds
  only what has no build yet. This is the way in; nothing below is needed for it.
- **A package of the Settings app** for people who would rather have it from
  their package manager. The shell plugin itself can't be a system package
  (Omarchy loads plugins from `~/.config/omarchy/plugins`), and the runner for
  Windows programs lives in the plugin's checkout, so the app is the part that
  packages well.

## AUR: windows-like-settings-git

`aur/windows-like-settings-git/PKGBUILD` builds the app from git, with the same
files as the package setup installs (`app/bin/install-files`). To publish it
(it needs an AUR account with an SSH key):

```sh
git clone ssh://aur@aur.archlinux.org/windows-like-settings-git.git /tmp/aur-wls
cp packaging/aur/windows-like-settings-git/PKGBUILD /tmp/aur-wls/
cd /tmp/aur-wls
makepkg -f            # builds and checks it (makes pkgver current)
makepkg --printsrcinfo > .SRCINFO
git add PKGBUILD .SRCINFO && git commit -m "windows-like-settings-git" && git push
```

Then `yay -S windows-like-settings-git` (or any AUR helper) installs it, and
setup sees it as the Settings app it would have installed.

## Omarchy's package repository

Omarchy's own apps are packaged in its repository (pkgs.omarchy.org), which is
how they show up in the app launcher without building. Getting the app there
takes a pull request to Omarchy's packaging, with a PKGBUILD like the AUR one
but from a release tag rather than git (`source=("$url/archive/v$pkgver.tar.gz")`
with its checksum), and their review. It is worth asking once the plugin has
users beyond this repository; until then the prebuilt package setup downloads
does the same job.
