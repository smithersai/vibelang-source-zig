# Changelog

## Unreleased

- Replace the local path join and trailing slash handling with the file
  service’s POSIX resolver. Source requests and directory listings keep
  the same path rules as 0.1.1.

## 0.1.1

- Update the shared file service to 0.2.0.
- Add a regression test for same-size edits with an unchanged modification
  time. The five public functions and their behavior are unchanged.

## 0.1.0

- Add directive recognition, source lookup and sorted directory listing for POSIX worktrees.
- Compare all five exports with VibeLang 0.0.13, 0.0.15 and 0.0.16.
