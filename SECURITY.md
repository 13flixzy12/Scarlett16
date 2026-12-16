# Security Policy

## Supported builds

Security fixes land on `main` and in the releases at
[github.com/13flixzy12/Scarlett16/releases](https://github.com/13flixzy12/Scarlett16/releases).
Builds from other branches or forks, third-party launchers and repacks are not covered.

## Reporting a vulnerability

**Do not open a public issue containing exploit details, tokens, personal data or a binary attachment.**

Use GitHub's **Report a vulnerability** control on the
[Security advisories page](https://github.com/13flixzy12/Scarlett16/security/advisories); reports sent there
are not public. If that control is unavailable, open an issue that only asks for a private channel,
without any details, and wait for a reply.

Please include:

- the exact commit, tag or release asset and its SHA-256;
- GPU and driver, and whether the build was built from source or downloaded;
- the smallest reproduction, or the affected file and line;
- the impact you believe it has;
- whether a binary, workflow, dependency or downloaded file is involved.

Never attach game files, saves, personal data or a prebuilt binary. A minimal text patch or a link to one is preferred.
Reports written with AI assistance are welcome when the tool and the evidence are disclosed.

## Scope

In scope: the source tree, `distro/Scarlett16`, the build scripts, CI workflows, release packaging and the release assets.
`scripts/get-runtimes.ps1` and `distro/Scarlett16/bin/download-xess.ps1` download runtimes from their publishers and
check them against pinned SHA-256 hashes; a way around that check is in scope.

Out of scope: game files and saves, third-party launchers, repacks, mods, anti-cheat or DRM bypasses, and anything
that needs a pirated or modified game copy. Bugs in LarpCity itself go to
[github.com/larpcity/larp](https://github.com/larpcity/larp/security/advisories).

## Verifying a download

Release assets are the files attached to a release. Hash the downloaded **archive before extracting** it
(`Get-FileHash -Algorithm SHA256 .\Scarlett16-win64.zip`) and compare it with the hash in the release notes.
