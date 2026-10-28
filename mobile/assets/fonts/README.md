# Web fonts (ADR-008)

Bundled so the website never fetches fonts from Google. Only the web uses
them (family names `WebRoboto`, `WebDevanagari`, `WebEmoji`); the apps keep
the system fonts.

| File | Source (github.com/google/fonts, main) | Licence | sha256 |
|---|---|---|---|
| Roboto.ttf | ofl/roboto/Roboto[wdth,wght].ttf | OFL 1.1 | d7598e12c5dbef095ff8272cfc55da0250bd07fbdecbac8a530b9b277872a134 |
| NotoSansDevanagari.ttf | ofl/notosansdevanagari/NotoSansDevanagari[wdth,wght].ttf | OFL 1.1 | 14ec4af41f27482216d1c2229f417ff9b1425e1babb014e57d1d40d03229853e |
| NotoEmoji.ttf | ofl/notoemoji/NotoEmoji[wght].ttf | OFL 1.1 | de6c18832938afc99caf132b39d6a30a19bac7f2e812e28db2535b4608d27551 |

Each download matched the Git blob hash GitHub lists for that file.
