# QuietBrowse support

Open Safari → Settings → Extensions and enable both **QuietBrowse Privacy** and **QuietBrowse Ads**. Privacy blocks known tracking requests and pings, and strips third-party cookies. Reload any tabs you already had open. Safari keeps filtering after you quit QuietBrowse.

## A page stopped working

1. Open **Edit rules** in QuietBrowse. Try **Pause Privacy** for a sign-in or checkout problem. This disables tracking protection on that site. Try **Pause Ads** for a missing page element.
2. Paste the page address on its own line. Only the hostname is saved, and the pause also covers its subdomains. Choose **Apply**, then refresh the page.
3. If needed, use **Pause both**. To resume, remove the domain from the relevant tabs and apply again. You can also disable content blockers in Safari’s settings for the website.

## A local filter import caused problems

Try **Reload filters**. To return to the lists shipped with the app, open **…** beside **Import…** and choose **Restore bundled filters**. If QuietBrowse reports damaged files, use the visible **Restore** button. This preserves readable site rules. If the settings file itself cannot be read, the app warns you before replacing it.

## Contact support

Email [help@tryzeus.app](mailto:help@tryzeus.app) or [open a public issue](https://github.com/anubhavmalhotra/QuietSafari/issues). Include your macOS and Safari versions, the public page URL without private parameters, which extensions were enabled and whether the issue appears after scrolling. Never send cookies or account details.

[Read the QuietBrowse privacy policy](PRIVACY.md).
