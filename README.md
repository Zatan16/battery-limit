# Battery Limit for Noctalia

A Noctalia panel and bar widget for the HP `battery-limit` command. Opening the
panel asks for your password once through Noctalia's polkit agent (`pkexec`),
shows the current charge threshold, and lets you set a new limit without another
password prompt.

## Install

```sh
noctalia msg plugins source add battery-limit git https://github.com/Zatan16/battery-limit
noctalia msg plugins update battery-limit
noctalia msg plugins enable zayaan/battery-limit
```

For a local checkout, add it as a path source instead:

```sh
noctalia msg plugins source add battery-limit path /path/to/battery-limit
```

Then open the panel from the bar widget or with:

```sh
noctalia msg panel-toggle zayaan/battery-limit:panel
```

## Repository layout

```
.
├── catalog.toml            # Noctalia source catalog
└── battery-limit/          # plugin directory (matches the id suffix)
    ├── plugin.toml
    ├── panel.luau
    ├── widget.luau
    ├── service.luau
    ├── lib/
    ├── scripts/
    ├── translations/en.json
    └── README.md           # full documentation
```

See [battery-limit/README.md](battery-limit/README.md) for usage, safety notes
and session files.

## Requirements

- Noctalia with plugin API 49 (built against Noctalia v5)
- `pkexec`, `bash`, and `battery-limit` on `PATH`

## License

MIT
