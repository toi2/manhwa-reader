# Put the app on your iPhone

You need your iPhone, its USB cable, Wi-Fi and an Apple Account. The first install takes the most work. After that, updates happen on the phone.

## 1. Install SideStore from your computer

SideStore is an app store that can install your own apps.

1. On the iPhone, install **LocalDevVPN** from the App Store. Open it, tap **Connect** and allow the VPN. It lets the phone talk to itself, which SideStore needs.
2. Plug the iPhone into the computer. Unlock it and tap **Trust**.
3. On the computer, open **iloader**. (Get it from [its official page](https://github.com/nab138/iloader).)
4. Sign in with your Apple Account, select your iPhone, and choose **Install SideStore (Stable)**.
   - If iloader cannot see the phone, run `sudo systemctl restart usbmuxd` in a terminal. That restarts the program that talks to iPhones over USB.

## 2. Let SideStore run

On the iPhone:

1. Go to **Settings > General > VPN & Device Management**, tap your Apple Account, and trust it.
2. Go to **Settings > Privacy & Security > Developer Mode** and turn it on. The phone restarts.
3. Open LocalDevVPN and make sure it is connected.
4. Open SideStore, sign in with the same Apple Account, go to **My Apps**, and tap **7 DAYS** next to SideStore.

## 3. Install Manhwa Reader

1. On the iPhone, open this link in Safari: `sidestore://source?url=https://github.com/toi2/manhwa-reader/releases/latest/download/source.json`
2. Confirm adding the source, then install **Manhwa Reader** from it. New versions will appear there too.

If the link does not work, download `ManhwaReader.ipa` from the [latest release](https://github.com/toi2/manhwa-reader/releases/latest), then tap **+** under **My Apps** in SideStore and choose the file.

## 4. Renew automatically

Apple makes free apps expire after 7 days. Renewing every day leaves room for a few failed tries.

1. Open **Shortcuts > Automation > +** and choose **Time of Day**. Pick a time when the phone is usually on Wi-Fi, set it to **Daily**, and choose **Run Immediately**.
2. Add LocalDevVPN's connect action, if it is offered. If not, leave LocalDevVPN connected.
3. Add SideStore's **Refresh All Apps** action.
4. Run it once by hand to check it.

The Shortcut may show an error even when it worked. Check the number of days left in SideStore under **My Apps**. If it drops to 2 or lower, connect LocalDevVPN and refresh there by hand.

## Good to know

- A free Apple Account can have 3 of these apps at a time, including SideStore.
- Do not delete Manhwa Reader to fix a problem: that deletes your library. Make a backup first in **More > Data and storage**.
- An iOS update can break the pairing. If refreshing stops working, plug in the phone, open iloader, and use **Manage Pairing File > Place** next to SideStore.
