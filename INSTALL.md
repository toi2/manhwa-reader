# Put the app on your iPhone

You need your iPhone, its USB cable and an Apple Account.

Apple removed **LocalDevVPN** from the App Store in December 2026. Many SideStore guides still ask for it. Way 1 does not need it.

## Way 1: Install over the cable (start here)

1. Download `ManhwaReader.ipa` from the [latest release](https://github.com/toi2/manhwa-reader/releases/latest).
2. Plug the iPhone into the computer. Unlock it and tap **Trust**.
3. Open **iloader** ([official page](https://github.com/nab138/iloader)), sign in with your Apple Account and select your iPhone.
4. Choose **Import IPA** and pick `ManhwaReader.ipa`.
5. On the iPhone, go to **Settings > General > VPN & Device Management**, tap your Apple Account and trust it.
6. Go to **Settings > Privacy & Security > Developer Mode** and turn it on. The phone restarts.

The app works for 7 days. To renew or update it, do steps 1 to 4 again **without deleting the app**, using the same Apple Account. Your library should stay, but make a backup first in **More > Data and storage**.

## Way 2: Renew on the phone with SideStore and WireGuard

SideStore can renew apps on the phone. It needs a VPN app that lets the phone talk to itself, and SideStore helpers now suggest [WireGuard](https://apps.apple.com/app/wireguard/id1441195209). It is not in every country's App Store, and this does not work for everyone yet.

1. In iloader, choose **SideStore (Stable)**.
2. In SideStore, go to **Settings > User Customizations > Export WireGuard Config**, and import that file into WireGuard.
3. In the same place, turn on **EMProxy (WireGuard) Server**.
4. Restart SideStore, then choose **Settings > Developer Options > Start EMProxy**.
5. Turn on the tunnel in WireGuard, sign in to SideStore, and refresh under **My Apps**.
6. To get updates, open this in Safari: `sidestore://source?url=https://github.com/toi2/manhwa-reader/releases/latest/download/source.json`

Once refreshing by hand works, automate it: **Shortcuts > Automation > + > Time of Day > Daily > Run Immediately**, then add SideStore's **Refresh All Apps** action. Check the days left in SideStore now and then, because it can fail without telling you.

## Problems

- **iloader login error -29004:** open iloader's settings and choose **Reset Anisette State**, then sign in again. Your password is not the problem.
- **iloader cannot see the phone:** run `sudo systemctl restart usbmuxd` in a terminal. That restarts the program that talks to iPhones over USB.
- A free Apple Account can have 3 of these apps at a time, including SideStore.
- Deleting Manhwa Reader deletes your library.
- Only download VPN apps from the App Store, not from websites offering "LocalDevVPN".
