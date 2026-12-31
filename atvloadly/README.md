# atvloadly: keeps Den alive on the Apple TV

Apple's free signing lasts seven days, and then Den stops opening until it is signed again.
[atvloadly](https://github.com/bitxeno/atvloadly) does that from this server: from three days before the end
it re-signs its copy of Den and reinstalls it over the network at night. No Mac needed, and Den keeps its data.

Off by default (`atvloadly_enabled`). The container's data is an Apple ID session and the TV pairing, so it is
deliberately in no backup: after a rebuild, repeat steps 2 to 4.

## Set up

The Apple TV and this server must be on the same network (Main).

1. **Install it.** Set `atvloadly_enabled: true` in `ansible/group_vars/all.yml`, then in `ansible/`:
   `ansible-playbook site.yml --tags atvloadly`. If Ansible's workers crash on a Mac, put
   `OBJC_DISABLE_INITIALIZE_FORK_SAFETY=YES` in front.
2. **Open the page and sign in.** It has no login of its own, so it is only reachable through SSH:
   `ssh -L 5533:127.0.0.1:5533 root@pve`, then http://localhost:5533. Sign in with the Apple ID whose team
   builds Den for the TV (see below). Use a separate one, not your everyday Apple ID: Apple does not support this
   kind of tool and sometimes locks accounts that use one.
3. **Pair the TV.** Turn off any VPN on it, open *Settings › Remotes and Devices › Remote App and Devices* and
   leave that screen open. Pick the TV on the page and type the code it shows.
4. **Install Den.** Run `make tv-ipa` in the Den repo, choose `.build/Den.ipa` on the page, and set the custom
   bundle identifier to Den's own (`DEN_BUNDLE_IDENTIFIER`). Left empty, atvloadly adds the team id and you
   get a second, empty Den.
5. **Check it.** One Den icon, still signed in. After the first refresh, the page shows a new date about seven
   days ahead.

### A separate Apple ID for the TV

Add it in Xcode (*Settings › Accounts*), then give the TV app its own lines in Den's `App/Config/Signing.xcconfig`:

```
DEN_DEVELOPMENT_TEAM[sdk=appletvos*] = <the new team>
DEN_BUNDLE_IDENTIFIER[sdk=appletvos*] = com.example.den.tv
```

The bundle identifier has to be new, because an identifier belongs to one team. The iPhone and iPad apps keep the
account they have. On the first build macOS asks for your login password so it can use the new certificate; choose
*Always Allow*.

To Den, a new identifier is a new device next to the old one. Set it up in this order:

1. On the TV, join your library, then install the plugins under *Settings › Plugins › Waiting for your approval*.
   Nothing streams until you do.
2. Close Den and open it again, so that it registers for "play on TV" with the plugins in place.
3. If the server wakes the TV, point its
   [wake controller](https://github.com/oxyc/den/blob/main/deploy/README.md#apple-tv-wake-controller) at the new
   identifier with `target`. It keeps opening the old one until you do.
4. Delete the old app. The two icons look the same, so do it by identifier from the Mac:
   `xcrun devicectl device uninstall app --device <the TV> <the old identifier>`.

atvloadly can refresh iPhones and iPads too, but calls that unreliable: the device has to be unlocked at the time.

## Working on Den

Only one of them should own the app. Before a stretch of `make tv`, turn the automatic refresh off on the page,
or it puts its older copy back. When you're done, upload a fresh `make tv-ipa` and turn it on again.

## When it stops working

- **Den doesn't open:** nothing is lost. Refresh it on the page, or run `make tv` from the Mac.
- **The TV isn't found, often after a tvOS update:** pair it again (step 3).
- **Sign-in fails (for example `-29004`):** don't keep retrying, that can get the account locked. Check that it
  still works on https://account.apple.com, reset the anisette data under *Settings › Advanced › Anisette
  Server*, wait a few hours and try once more.
- **Logs:** `incus exec atvloadly -- journalctl -u atvloadly -n 100`

To update, change the version and digest in `quadlet/atvloadly.container` and run step 1 again.
