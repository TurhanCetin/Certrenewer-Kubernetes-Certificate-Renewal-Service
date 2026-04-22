# CHANGELOG

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-04-22

### Changed
- Re-enabled the 60-day threshold logic for certificate expiration checking.
- Improved logging for force renewals to make it explicit when expiration dates are ignored.
- Made all shell scripts (`.sh`) executable by default upon repository clone.
- Integrated GitHub Actions CI for automated linting (ShellCheck) and unit testing.

## [1.0.0] - 2026-02-23

### Added
- Initial release of the Kubernetes Certificate Renewer.
- Automated certificate expiration checks via `kubeadm`.
- Auto-renewal logic for certificates expiring in less than 60 days.
- Systemd integration with customized `k8s-cert-renew.service` and `k8s-cert-renew.timer`.
- Safe static pod restarts via `touch` mechanism on `/etc/kubernetes/manifests/*.yaml`.
- Telegram notification integration (Success, Failed, Skipped states).
- Configurable `install.sh` installation script supporting `-c` (Company) and `-k` (Cluster) arguments.
- Force flag (`-f` or `--force`) support for manual ad-hoc certificate renewal.
- Uninstallation script (`uninstall.sh`) for safe removal of the service and timers.
