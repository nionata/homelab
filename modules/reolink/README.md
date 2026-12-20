# Reolink

Reolink cameras run local-only. They could use Reolink's cloud (P2P relay, push notifications, remote viewing), but we don't: no cloud account, no internet access. All access routes through Home Assistant and Tailscale instead.

## Local-only use

- **Battery cameras need a hub.** On their own they wake up and push events through Reolink's cloud. The Home Hub Pro does both locally, over its own Wi-Fi.
- **No Reolink account.** Cameras bound to an account stop accepting local password logins.
- **Remote access is Tailscale**, not Reolink's P2P relay, which is turned off.
- **No internet** means no NTP and no self-updating firmware on the hub. Home Assistant covers both.

Devices:

- [x] Home Hub Pro (firmware v3.3.0.466, 1 TB HDD)
- [ ] Argus MagiCam (#66)
- [ ] Battery doorbell (#67)

## How Reolink devices work

### Protocols and ports

| Port | Service | Factory state | reolink-cli | Reolink app | Home Assistant |
| --- | --- | --- | --- | --- | --- |
| 9000 | Baichuan, Reolink's own protocol | On | ✓ | ✓ | ✓ push events |
| 443 / 80 | Web UI and HTTP API (80 only redirects) | Off | | | ✓ polling, commands |
| 554 | RTSP | Off | | | ✓ streams |
| 8000 | ONVIF | Off | | | Fallback only |
| 6666 | Unknown (hub only, silent) | Unknown | | | |

### Factory state and registering

A new device has a blank admin password, only Baichuan open, and P2P on. `reolink-register` (`pkgs/reolink-register`) sets it up:

1. Logs in over Baichuan and enables HTTPS. reolink_aio can't set passwords over Baichuan.
2. Over HTTPS: sets the admin password (`ModifyUser`), enables RTSP and ONVIF, and disables P2P.

```bash
sudo reolink-register <ip> <password-file>
```

`reolink-cli users passwd` and `config set network` work over Baichuan alone. That's untested here.

### Addressing

- Before it gets a DHCP lease, a device sits on a fallback IP (`192.168.0.3` for the hub).
- Devices arrive asking for a remembered 172.16.25.x address. The hub asked for `.79`.
- **The hub's internal camera Wi-Fi is 172.16.25.x** ([Reolink moderator](http://web.archive.org/web/20260214163006/https://community.reolink.com/topic/15623/the-local-lan-network-breakdown-of-home-hub)). Never put its uplink on that range. When we did, it went deaf to unicast IPv4 after any link change: ARP, broadcasts and IPv6 link-local kept working, and only a reboot helped. [Reolink's offline guide](https://support.reolink.com/hc/en-us/articles/26326599823513-Reolink-Home-Hub-Offline-Help) warns about it.
- The hub's WAN port is the uplink. Its LAN port is the private camera side.

### Discovery

`reolink-cli discover` broadcasts to UDP 2000, and devices reply to UDP 3000. The sender needs a routable address, because a device can't answer a link-local sender (#33).

```bash
sudo nix shell nixpkgs#tcpdump -c tcpdump -ni <interface> -e -vv -c 25   # MAC, requested IP, fallback IP
reolink-cli discover | jq .
```

### The hub's DHCP client

BusyBox `udhcp 1.31.1`. It ignores link changes:

1. From half the lease, it unicasts renewals.
2. In the last minute, it broadcasts.
3. At expiry, it rediscovers.

A hub that has gone deaf therefore recovers by itself when its lease expires. That was observed on 2026-12-19.

### Pairing battery cameras

Battery cameras join the hub's Wi-Fi ([Home Hub FAQ](https://support.reolink.com/hc/en-us/articles/33952740443161-Reolink-Home-Hub-Series-FAQ/)). The MagiCam is [factory-supported](https://support.reolink.com/hc/en-us/articles/32379509281561-Reolink-Home-Hub-Compatibility). In the Reolink app:

1. Open the hub, tap "+", and scan the camera's UID sticker.
2. Choose "Not in the same LAN".
3. Confirm the app is using the hub's `REOLINK-HP…` Wi-Fi.
4. Hold the phone's QR code about 20 cm from the lens.

Skip microSD, since the hub records to its disk.

Wi-Fi details reach a QR-setup camera only through that code. The payload is `<QR><S>ssid</S><P>password</P></QR>`. The MagiCam has no Bluetooth setup. `reolink-cli hub add` only binds cameras the hub can already reach. neolink and [bairelay](https://github.com/mgc8/bairelay) can't provision cameras.

### Home Assistant

HA connects out to the device:

- **443:** polling and commands
- **9000:** a held Baichuan connection for push events
- **554:** RTSP streams
- **8000:** ONVIF, a fallback only (its push needs the device to reach HA's webhook)

A battery camera added straight to HA has to push to that webhook itself. A hub relays its cameras' events over the 9000 connection instead.

- **Firmware:** HA checks Reolink's download center and uploads updates to the device itself.
- **Time:** HA has a sync-time button.
- **Discovery:** HA only discovers Reolink devices through its `dhcp` integration.

## Our setup

`homelab.reolink` (`modules/reolink/default.nix`), enabled on homemac:

- **Hub uplink:** homemac's USB Ethernet (`enp0s20u1`) on `10.25.0.0/24`. DHCP pins the hub at `10.25.0.79` and offers homemac as router, with no DNS or NTP.
- **Firewall** (nftables):
  - Forwarding is allowed only for new connections from the tailnet to the hub. The hub can reply but never start a connection to the LAN, the internet or the tailnet.
  - The hub reaches homemac only for DHCP (UDP 67) and discovery replies (UDP 3000).
- **Tailscale:** routes `10.25.0.79/32`. Approve the route in the admin console whenever it changes. On macOS, turn on "Use Tailscale subnets". The Reolink app connects to `10.25.0.79`, port 9000, with no cloud sign-in.
- **Home Assistant:**
  - loads the `reolink` integration. Add the hub once in the UI by IP.
  - syncs the hub's clock daily at 03:30. NTP is #69.
  - doesn't load `dhcp` discovery. The hub's address is pinned.
- **Tools:** `reolink-cli` (unfree) and `reolink-register`.
- **Recovery:** `button.reolink_home_hub_pro_restart` while the hub is reachable, a smart plug (#68) otherwise. A deaf hub recovers within an hour, since leases last 1 hour.
- **Link:** 100 Mb/s full duplex. While it had no address, and on 172.16.25.x without a gateway, the hub reset its link every 1 to 2 minutes. It hasn't since moving to `10.25.0.0/24` with homemac as gateway. Which change stopped it is unknown.

## Open questions

- Does the hub survive a link drop on `10.25.0.0/24`? (#68)
- What's on TCP 6666?
- Does a camera's push event reach HA? (#66)
- Streaming latency (#66)
- Rename `enp0s20u1` to a stable name matched by MAC (`systemd.network.links`). Needs a replug or reboot.
