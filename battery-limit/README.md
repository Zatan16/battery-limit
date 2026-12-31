# Battery Limit

Noctalia panel and bar widget for the HP `battery-limit` command. Opening the
panel asks for your password once through Noctalia's polkit agent (`pkexec`),
shows the output of `battery-limit status`, and then lets you enter a new charge
threshold without another password prompt.

## Plugin

| Field | Value |
| --- | --- |
| ID | `zayaan/battery-limit` |
| Panel | `zayaan/battery-limit:panel` |
| Widget | `zayaan/battery-limit:widget` |

## Install

This repository is a Noctalia plugin source. Its root `catalog.toml` indexes
the single plugin in `battery-limit/`.

1. Add the repository as a source and refresh it:

   ```sh
   noctalia msg plugins source add battery-limit git https://github.com/Zatan16/battery-limit
   noctalia msg plugins update battery-limit
   ```

   For a local checkout, add its path instead:

   ```sh
   noctalia msg plugins source add battery-limit path /path/to/battery-limit
   ```

2. Enable the plugin:

   ```sh
   noctalia msg plugins enable zayaan/battery-limit
   ```

3. Open the panel from the bar widget, a Noctalia keybind, or:

   ```sh
   noctalia msg panel-toggle zayaan/battery-limit:panel
   ```

## Usage

Open the panel from the bar widget, or run:

```sh
noctalia msg panel-toggle zayaan/battery-limit:panel
```

Authenticate in the polkit prompt that appears when the panel opens. Noctalia
keeps one panel open at a time, so the polkit prompt briefly replaces the
Battery Limit panel; it reopens automatically once authentication succeeds (or
shows the error with a retry button if authentication is cancelled). The panel
then shows the current status from `battery-limit status`. Enter a whole number
from `0` to `100`, or `off`, and press Enter or **Apply**.

- `1`–`99` sets that stop threshold (with the command's usual stop-5% resume
  threshold).
- `100` disables the limit, matching `battery-limit 100`.
- `off` disables the limit, matching `battery-limit off`.
- `0` is accepted and treated as `off`.

Values are validated before being sent to the helper. The helper keeps the
authenticated root session open for up to five minutes of inactivity, then
exits; closing the panel also ends the helper session. Reopening the panel asks
for authentication again.

## Requirements

Commands on `PATH`: `pkexec` and `battery-limit`. The helper additionally uses
`bash` (launched as the root-owned pkexec target) and standard coreutils found
on the NixOS system path.

The helper runs as root only for the lifetime of an open panel session. It
accepts only `off`, `1`–`99`, or `100` from the request file and invokes
`battery-limit` with a validated single argument, never through `eval`.

## Notes

Session files live under `noctalia.pluginDataDir()/run` and are cleaned up as
sessions exit. A small headless service entry watches the pending session and
reopens the panel after the polkit prompt closes. The plugin requires
`plugin_api` 43.
