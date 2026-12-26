# Lefyi mobile

See the [local setup](../../README.md) for SDK versions, API setup and emulator flags. Android demo traffic is limited to debug builds and local development hosts. Unconfigured builds expose no demo actions.

After installing the debug APK on a Windows-hosted Android emulator, run `./infra/android-smoke.ps1 -Device emulator-5580` from the repository root using your actual device ID. This exercises the local demo and updates the demo users' branch preferences.
