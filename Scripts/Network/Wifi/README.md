# `kings wifi`

```bash
kings wifi status | on | off
kings wifi join "<ssid>"
kings wifi run "<ssid>" --host <ip> -- kings robot clean office
```

`run` turns the Wi-Fi on if needed, waits for `<ip>` to answer through it, joins `<ssid>` only if it
doesn't, runs the command and turns the Wi-Fi off again if it was off. It exits with the command's code.

The network is checked by reaching a host because recent macOS versions hide the network name from
scripts. If joining needs a password: `kings secret set WIFI_<SSID>_PASSWORD` (the name in capitals,
anything that isn't a letter or digit as `_`).

`KINGS_WIFI_WAIT` (seconds, default 30) is how long it waits after joining.
