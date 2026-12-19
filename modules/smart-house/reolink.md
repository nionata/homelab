# Reolink

Reolink devices run offline, with no Reolink cloud account. The Home Hub Pro is cabled to homemac's USB Ethernet adapter, the **hub uplink**. Battery cameras join the hub's own Wi-Fi. Config: `configurations/homemac/configuration.nix`.

| Device | MAC | IP | Notes |
| --- | --- | --- | --- |
| Home Hub Pro | `ec:71:db:62:88:a7` | `10.25.0.79` | Firmware v3.3.0.466. Password in `/root/reolink-hub-password` on homemac. 1 TB HDD |
| Argus MagiCam | | | Not paired yet (#66) |
| E1 Pro | `ec:71:db:47:a1:b8` | | Not connected. HA entry disabled. Password only in HA's config entry |

## Hub uplink

- homemac serves DHCP on `10.25.0.0/24`, pins the hub by MAC, and offers itself as router. It offers no DNS or NTP.
- Tailnet clients reach the hub through a `10.25.0.79/32` subnet route. The hub can only reply.
- The hub can't reach the LAN, the internet, or homemac beyond DHCP (UDP 67) and discovery replies (UDP 3000). IPv6 isn't forwarded.

### Never use 172.16.25.0/24

The hub's internal camera Wi-Fi is 172.16.25.x ([Reolink moderator](http://web.archive.org/web/20260214163006/https://community.reolink.com/topic/15623/the-local-lan-network-breakdown-of-home-hub)). [Reolink's offline guide](https://support.reolink.com/hc/en-us/articles/26326599823513-Reolink-Home-Hub-Offline-Help) warns against uplinks on it. Devices still arrive asking for 172.16.25.x in DHCP: the E1 Pro asked for `.37`, the hub for `.79`.

On that range, every uplink setup while running left the hub deaf to unicast IPv4. That covers lease changes, replugs and its own link resets. ARP, broadcasts and IPv6 link-local still worked. A fresh boot worked until the next link drop. The likely cause is a route clash with its internal network. On `10.25.0.0/24` it took its lease and answered at once.

### Recovering a deaf hub

The hub's DHCP client is BusyBox `udhcp 1.31.1`. It ignores link changes:

1. From half the lease, it unicasts renewals. A deaf hub misroutes these.
2. In the last minute, it broadcasts.
3. At expiry, it rediscovers.

Leases are 1 hour, so a deaf hub recovers within an hour of its last lease. This was observed on 2026-12-19; the capture is in `/root/hub-link-20261219.pcap`. `button.reolink_home_hub_pro_restart` works while it's reachable. A smart plug (#68) covers the rest.

### Link notes

- 100 Mb/s full duplex, with no Energy-Efficient Ethernet.
- With no lease, the hub reset its link every 1 to 2 minutes.

## Finding a device

```bash
# MAC, requested address (DHCP option 50), fallback IP
sudo nix shell nixpkgs#tcpdump -c tcpdump -ni enp0s20u1 -e -vv -c 25

reolink-cli discover | jq .
```

Discovery probes go to UDP 2000, and replies come back to UDP 3000. It needs a routable address on homemac's side, because a device can't answer a link-local sender (#33). Before it has a lease, the hub sits on fallback `192.168.0.3`.

## Registering

Factory state: blank admin password, only Baichuan (9000) open, P2P on.

`reolink-register.py`:

1. Logs in over Baichuan and enables HTTPS. reolink_aio can't set passwords over Baichuan.
2. Over HTTPS: sets the admin password (`ModifyUser`), enables RTSP and ONVIF, and disables P2P.

```bash
sudo sh -c 'umask 077; tr -dc A-Za-z0-9 </dev/urandom | head -c 24 > /root/reolink-hub-password'
sudo nix shell --impure --expr \
  '(builtins.getFlake "nixpkgs").legacyPackages.x86_64-linux.python3.withPackages (p: [p.reolink-aio])' \
  -c python3 -I reolink-register.py <ip> /root/reolink-hub-password
```

Untested alternative: `reolink-cli users passwd` and `reolink-cli config set network` work over Baichuan, which may avoid enabling HTTPS.

Open ports on the hub:

| Port | Service |
| --- | --- |
| 80 | Redirect to HTTPS |
| 443 | Web UI and API |
| 554 | RTSP |
| 8000 | ONVIF |
| 9000 | Baichuan |
| 6666 | Unknown. Silent |

## Pairing battery cameras

Battery cameras join the hub's Wi-Fi ([Home Hub FAQ](https://support.reolink.com/hc/en-us/articles/33952740443161-Reolink-Home-Hub-Series-FAQ/)). The MagiCam is [factory-supported](https://support.reolink.com/hc/en-us/articles/32379509281561-Reolink-Home-Hub-Compatibility).

In the Reolink app:

1. Open the hub, tap "+", and scan the camera's UID sticker.
2. Choose "Not in the same LAN".
3. Confirm it's using the hub's `REOLINK-HP…` Wi-Fi.
4. Hold the phone's QR code about 20 cm from the lens.

Skip microSD, since the hub records to its disk. Don't add the camera to a Reolink cloud account: cloud-bound cameras refuse local logins.

Wi-Fi details reach the MagiCam only through that QR code. The payload is `<QR><S>ssid</S><P>password</P></QR>`. The MagiCam has no Bluetooth setup. `reolink-cli hub add` only binds cameras the hub can already reach. neolink and bairelay can't provision cameras.

## Hub vs direct battery cameras

The hub wakes battery cameras and relays their events locally. A battery camera added straight to HA has two problems:

- It must push events to an HA webhook on 8123, if its firmware supports that.
- It normally wakes and pushes through Reolink's cloud (`p2p*`/`pushx.reolink.com`). Offline, that needs a fake like [bairelay](https://github.com/mgc8/bairelay).

## Home Assistant

Add the integration under Settings → Devices & Services → Reolink, with the device's IP, user `admin` and its password. Paired cameras appear as channels of the hub.

HA connects out to the hub:

- **443:** polling and commands
- **9000:** a held Baichuan connection for push events
- **554:** RTSP streams
- **8000:** ONVIF, a fallback only. The hub can't reach HA's webhook. Long-polling still works.

**Time:** `reolink_hub_time_sync` presses the hub's sync-time button daily. NTP is #69.

**Firmware:** HA checks Reolink's download center from homemac. It uploads the firmware to the hub itself, since the hub can't download it.

**Discovery:** HA only discovers Reolink devices through its `dhcp` integration, which isn't loaded. Devices are added by IP, with addresses pinned, so discovery isn't needed.

The web UI's playback search fails with `rcvfailed` (-17) until a camera has recordings.

E1 Pro password:

```bash
sudo nix run nixpkgs#jq -- -r '.data.entries[] | select(.title=="E1 Pro") | .data.password' /var/lib/hass/.storage/core.config_entries
```

## Tailscale

Approve the `10.25.0.79/32` route in the admin console whenever it changes. On macOS, turn on "Use Tailscale subnets". In the Reolink app, add the hub by IP (`10.25.0.79`, port 9000), and skip the cloud sign-in.

## Open questions

- Does the hub survive a link drop on `10.25.0.0/24`? (#68)
- What's on TCP 6666?
- Confirm a push event reaches HA once a camera is paired (#66).
- Rename `enp0s20u1` to a stable name matched by MAC (`systemd.network.links`). Needs a replug or reboot.
- Streaming latency (#66).
