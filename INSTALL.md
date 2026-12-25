# Put the app on your iPhone

You need an iPhone and an Apple Account. Apple removed **LocalDevVPN** from the App Store in December 2026, so ignore guides that ask for it.

## Way 1: On the iPhone with siboot (iOS 27, start here)

[siboot](https://github.com/FrizzleM/siboot) is a separate project that installs and renews apps on the phone. It asks for your Apple password. A spare Apple Account is the safer choice.

1. From the App Store, install [WireGuard](https://apps.apple.com/app/id1441195209) and [a-Shell mini](https://apps.apple.com/app/id1543537943).
2. In Safari, download [ManhwaReader.ipa](https://github.com/toi2/manhwa-reader/releases/latest/download/ManhwaReader.ipa) and [Loopback.conf](https://sideinstaller.net/loopback).
3. In WireGuard, tap **+ > Create from file or archive**, pick Loopback, and turn it on.
4. Turn on **Settings > Privacy & Security > Developer Mode**. The phone restarts.
5. Turn Loopback on again if needed. Open a-Shell mini, paste this and press Return:
   `curl -fsSL https://raw.githubusercontent.com/FrizzleM/siboot/main/ashell/install.sh | sh`
6. On the **Install** tab, choose your own IPA, pick `ManhwaReader.ipa`, and tap **Install**. Follow the pairing steps it shows, then sign in.
7. Trust your Apple Account in **Settings > General > VPN & Device Management**.

### Renew every day

Free apps stop opening after 7 days. In the **Shortcuts** app, make a shortcut named **Renew apps** with these actions:

1. **Set VPN**: Connect, Loopback.
2. **Wait**: 3 seconds.
3. **Execute Command** (from a-Shell): `siboot refresh`. Under **Show More**, set **Open the app to execute the commands?** to **Yes**.

Run it once by hand. a-Shell should open and answer "Refreshed ...".

Then go to **Automation > New Automation > Time of Day**, choose **Daily** and **Run Immediately**, and pick **Run Shortcut > Renew apps**. Choose a time when the phone is on Wi-Fi and unlocked, and leave a-Shell in front until it answers.

### Update

Download the new `ManhwaReader.ipa` and install it again with the same Apple Account. **Do not delete the app first**, because that erases your library.

## Way 2: Install over the cable with iloader

1. Download `ManhwaReader.ipa` from the [latest release](https://github.com/toi2/manhwa-reader/releases/latest).
2. Plug the iPhone into the computer. Unlock it and tap **Trust**.
3. Open **iloader** ([official page](https://github.com/nab138/iloader)), sign in with your Apple Account and select your iPhone.
4. Choose **Import IPA** and pick `ManhwaReader.ipa`.
5. On the iPhone, go to **Settings > General > VPN & Device Management**, tap your Apple Account and trust it.
6. Go to **Settings > Privacy & Security > Developer Mode** and turn it on. The phone restarts.

The app works for 7 days. To renew or update it, do steps 1 to 4 again **without deleting the app**, using the same Apple Account. Your library should stay, but make a backup first in **More > Data and storage**.

## Way 3: Renew on the phone with SideStore and WireGuard

SideStore can renew apps on the phone. It needs a VPN app that lets the phone talk to itself, and SideStore helpers now suggest [WireGuard](https://apps.apple.com/app/wireguard/id1441195209). It is not in every country's App Store, and this does not work for everyone yet.

1. In iloader, choose **SideStore (Stable)**.
2. In SideStore, go to **Settings > User Customizations > Export WireGuard Config**, and import that file into WireGuard.
3. In the same place, turn on **EMProxy (WireGuard) Server**.
4. Restart SideStore, then choose **Settings > Developer Options > Start EMProxy**.
5. Turn on the tunnel in WireGuard, sign in to SideStore, and refresh under **My Apps**.
6. To get updates, open this in Safari: `sidestore://source?url=https://github.com/toi2/manhwa-reader/releases/latest/download/source.json`

Once refreshing by hand works, automate it: **Shortcuts > Automation > + > Time of Day > Daily > Run Immediately**, then add SideStore's **Refresh All Apps** action. Check the days left in SideStore now and then, because it can fail without telling you.

## Problems

- **iloader login error -29004:** Apple is refusing iloader's made-up computer ID, not your password. Use Way 1, which tries new IDs by itself. In iloader, **Reset Anisette State** in the settings gives you one new ID per try.
- **iloader cannot see the phone:** run `sudo systemctl restart usbmuxd` in a terminal. That restarts the program that talks to iPhones over USB.
- A free Apple Account can have 3 of these apps at a time, including SideStore.
- Deleting Manhwa Reader deletes your library.
- Only download VPN apps from the App Store, not from websites offering "LocalDevVPN".
