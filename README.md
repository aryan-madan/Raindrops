<div align="center">
  <img src="./assets/icon.png" alt="Raindrops app icon" width="120">

  # Raindrops

  <p>Break the walled garden.<br>Share files from your Mac with anything that has a browser.</p>
</div>

## Screenshots

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="./assets/host.png?v=2" alt="The Raindrops Mac app with shared photos and messages" width="230"><br><sub>Mac app</sub></td>
      <td align="center"><img src="./assets/panel.png?v=2" alt="Raindrops settings with sharing, PIN, and guest approval" width="230"><br><sub>Settings</sub></td>
      <td align="center"><img src="./assets/attachments.png" alt="Raindrops attachments page with shared photos" width="230"><br><sub>Attachments</sub></td>
    </tr>
    <tr>
      <td align="center"><img src="./assets/notice.png" alt="A join request from Aryan in the Raindrops Mac app" width="230"><br><sub>Join request</sub></td>
      <td align="center"><img src="./assets/guest.png" alt="The Raindrops guest client in a browser" width="230"><br><sub>Guest chat</sub></td>
      <td align="center"><img src="./assets/join.png" alt="The guest join screen" width="230"><br><sub>Joining</sub></td>
    </tr>
  </table>
</div>

## The idea

AirDrop is lovely until the other person is on Android, Windows, or Linux. Raindrops turns your Mac into the sharing point instead: the Mac app starts a small server, you share its link, and anyone with a browser can join. Files land straight on your machine, untouched and at full quality.

<!-- Demo video: assets/demo.mp4 -->

## Getting started

Requires macOS 26 (Tahoe) on Apple Silicon, Node.js, and the Xcode command line tools.

```sh
npm install
npm run mac
```

That builds the web client, fetches the pinned Cloudflared release (verifying its SHA-256), compiles the SwiftUI app, and opens it. To open the built app again later:

```sh
open app/Raindrops.app
```

For the browser client alone:

```sh
npm install
npm run dev
```

## License

[AGPL-3.0](./LICENSE)

---

<div align="center">
  <sub><a href="https://github.com/aryan-madan/Raindrops">GitHub</a> · <a href="./LICENSE">License</a></sub>
  <br><br>
  Made with ❤️ by Ary
</div>
