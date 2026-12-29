# Changelog

All notable changes to this project are documented in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.1.0] - 2026-12-29

If you use Stoker 1.0.0, install this version manually from the DMG. Starting with
1.1.0, you can install future updates directly in Stoker.

### Added
- Manage login items under Tools. You can see which apps, documents and folders open
  when you log in and add or remove entries without deleting the files.
- Stoker checks GitHub for updates at launch and every hour. Install an available
  update from the window banner or from Settings › Updates.
- In Settings › Updates, you can turn off automatic checks, check manually, include
  beta releases and choose when to see release notes.

## [1.0.0] - 2026-12-29

The first public version of Stoker.

### Added
- One window for all `launchd` agents and daemons from your account, global folders, macOS
  and Homebrew, with search, filters, favorites and notes.
- An editor with a form, a live XML preview, validation and a palette of `launchd` keys.
- Loading, unloading, starting, stopping, restarting, enabling and disabling services, with
  the new state confirmed afterwards.
- Schedules from calendar dates, intervals or cron expressions, plus crontab import and
  export.
- Personal copies of Homebrew services that leave the package files unchanged.
- Output, error output and `launchd` messages for each service.
- An optional assistant for local or external AI models that sends a request only after you
  approve it. It also works with a Claude or ChatGPT subscription through Claude Code or
  Codex, lists the models of that plan and points to the installation guide if the program
  is missing. Suggested questions match the selected service.
- Built-in help that starts with an introduction to background services and Stoker.
- An interface in English and German that can be switched while the app is running.
- Copyright and license in the About window.
