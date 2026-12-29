# ImmichKiosk screensaver for LG webOS TVs

> [!NOTE]
> This project was written mostly by AI (Claude), with direction, testing and
> review by a person. Check the code yourself before you run it on your TV.

A [Glasshouse](https://github.com/rorygallagher2024/glasshouse) screensaver for
rooted LG webOS TVs that shows photos from
[ImmichKiosk](https://github.com/damongolding/immich-kiosk), with their details
styled as Kiosk shows them.

It is native QML, not a web page, so it does not depend on the TV's old built-in
browser. Each photo crossfades into the next and slowly zooms and drifts while
it is shown, towards any faces in it, and the caption alternates between the
bottom-left and bottom-right corners, so nothing stays still on an OLED panel.

## Requirements

- A rooted LG webOS TV (webOS 4 or later) running Glasshouse.
- An ImmichKiosk server (0.49.0+) the TV can reach.
  - Photos come from Kiosk's `/image/data` endpoint, which returns the photo's
    address and its details. A Kiosk without it still works: the screensaver
    falls back to `/image`, without captions.
  - Each request tells Kiosk the last 20 photos shown, so it skips them while
    there are others to show. The list starts empty each time the screensaver
    starts.
  - Zooming towards faces needs a Kiosk whose `/image/data` returns `focus`.
    Without it, photos zoom on their middle. To turn it off, put
    `image_effect=none` in `params`.

## Install

1. Copy the example config and set your Kiosk's address:

   ```sh
   cp immich-kiosk/config.example.json immich-kiosk/config.json
   ```

2. Copy the folder to the TV, replacing any copy already there:

   ```sh
   ssh root@<TV-IP> 'rm -rf /var/lib/tvweb/screensavers/immich-kiosk'
   scp -r immich-kiosk root@<TV-IP>:/var/lib/tvweb/screensavers/
   ```

   Or, with [Task](https://taskfile.dev), put `TV_IP=<TV-IP>` in `.env` and run
   `task deploy`.

3. In Glasshouse's Screensaver tab, choose **Immich Kiosk** under "Added on this
   TV". Choose it again after each change: Glasshouse copies a screensaver's
   files when it is chosen.

## Settings

### Glasshouse dropdown

**Photos** picks which photos are shown, as Kiosk query options. Add your own in
`immich-kiosk/saver.json`, e.g.
`{ "id": "family", "name": "Family album", "value": "album=ALBUM_ID&layout=landscape" }`.
Values may only use letters, digits and `. = & - _`.

### `config.json`

| Key | Default | Meaning |
| --- | --- | --- |
| `kioskUrl` | | Your Kiosk's address, e.g. `http://192.168.1.10:3000`. |
| `password` | `""` | Kiosk's password, if it has one. |
| `params` | `""` | Further Kiosk options for every request, e.g. `image_date_format=DDDD D MMMM`. |
| `intervalSec` | `30` | Seconds per photo. |
| `debug` | `false` | Shows where each photo came from at the top of the screen. |
| `caption.show` | `true` | Shows each photo's details with it, as Kiosk does; `false` hides them. |
| `caption.fontSize` | `17.6` | Text size in pixels; Kiosk's size on a 1920 wide screen. Icons, spacing and the shading scale with it. |
| `caption.padding` | Kiosk's 1rem | Pixels from the bottom and side edges of the screen. |
| `caption.date`, `time`, `location`, `people`, `age`, `albums`, `description`, `camera`, `exif` | | `true` or `false` turns the matching Kiosk `show_*` setting on or off. Left out, it follows your Kiosk's own config. |
| `caption.memory` | `true` | Shows the memory title ("5 years ago") when there is one. |

The date uses your Kiosk's date and time formats.

## Licence

GNU Affero General Public License v3.0, as ImmichKiosk; see [LICENSE](LICENSE).
The font and icons keep their own licences, below.

## Credits

- Font: [Barlow](https://github.com/jpt/barlow), SIL Open Font License
  (`immich-kiosk/fonts/OFL.txt`), as used by ImmichKiosk.
- Icons: [Font Awesome Free](https://fontawesome.com), CC BY 4.0, rendered from
  the icons ImmichKiosk uses (`immich-kiosk/images/CREDITS.txt`).
