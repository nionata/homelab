# smart-house

## Onboarding a fresh install

Steps that still happen in the HA UI after deploying to a host with no existing `/var/lib/hass`:

1. Create the user account
2. Set the location
3. Create accounts for other household members
4. Add Apple TV
5. Add System Monitor, then enable these entities (the rest stay disabled):
   - Disk usage
   - Last boot
   - Load (1 min)
   - Memory usage
   - Processor use
   - Processor temperature
   - Swap usage
   - CPU pressure (some, 60s average)
6. Approve the discovered WLED device
7. Configure the mobile app
8. Plug in the zigbee USB device and register devices
9. Approve the discovered Piper (Wyoming Protocol) device. Then pick Piper as the text-to-speech engine under Settings → Voice assistants.
10. Add the Music Player Daemon integration with host `127.0.0.1`. The door chime automation expects it as `media_player.rack_homemac`.
11. Set the time helpers (Hatch Alarm Time, Weekday Coffee Time, Weekend Coffee Time). They start at 00:00.
12. Set "Show as" to Power on `binary_sensor.third_reality_inc_3rsp02064z_opening` and `…_opening_2`, so the alarm doesn't count them as doors (`alarm.md`).
13. Add each Reolink device by IP with the Reolink integration. Registration and passwords are covered in `reolink.md`.
