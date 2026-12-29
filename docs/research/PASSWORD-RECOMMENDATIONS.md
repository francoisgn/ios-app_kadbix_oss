# Password recommendations: what official guides say

Research for the generator's presets and strength landmarks (#136, #135; owner feedback F13, F14). Every figure below is
quoted from its source, read on the date given; nothing is paraphrased as a quote. Sources not yet read are listed at
the end.

## ANSSI (France): guide ANSSI-PG-078, version 2.0, 08/10/2021

"Recommandations relatives à l'authentification multifacteur et aux mots de passe", ANSSI with the CNIL.
https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf
(read 2026-12-09). Page numbers are the printed folios (PDF page = folio + 2). Licence: "Il constitue une production originale de l'ANSSI placée sous le régime de la « Licence
Ouverte v2.0 » publiée par la mission Etalab" — reusable "sous réserve de mentionner sa paternité (source et date de la
dernière mise à jour)" (page 1).

| Ref | Quote | Page |
|---|---|---|
| §4.2 | « La robustesse d'un mot de passe est généralement mesurée au moyen de l'entropie, exprimée en bits. » | 27 |
| R21 | « Il est recommandé de définir une longueur minimale pour les mots de passe lors de leur création en fonction du niveau de sécurité visé par le système d'information. » | 28 |
| Table 3 | « Recommandations concernant les longueurs minimales des mots de passe », for a set of 90 characters (« minuscules, majuscules, chiffres et certains caractères spéciaux »). Columns « Niveau de sensibilité » (of the context) / « Longueur minimale en nombre de caractères » / « Taille de clé équivalente en bits [5] »: faible à moyen, entre 9 et 11, ≈ 65; moyen à fort, entre 12 et 14, ≈ 85; fort à très fort, au moins 15, ≥ 100. The guide adds that these examples « concernent surtout les mots de passe devant être mémorisés par un humain » and that the levels need « une analyse de risque » | 28 |
| §4.2 | « Pour ceux ne devant pas être mémorisés, il est recommandé que la longueur minimale soit très grande (supérieure à 20 caractères par exemple). » | 28 |
| §4.2 | Phrases de passe : « choisir aléatoirement un certain nombre de mots parmi un corpus déterminé (comme le dictionnaire de la langue française). À entropie égale, les phrases de passe sont souvent bien plus longues que les mots de passe « classiques » » | 29 |
| R22 | « Selon les systèmes, il est recommandé de ne pas fixer de limite à la longueur maximale d'un mot de passe afin de permettre aux utilisateurs d'avoir recours à des phrases de passe ou longs mots de passe. » It then finds « raisonnable de fixer une valeur limite (plusieurs centaines de caractères par exemple) » against denial of service | 29 |
| R28 | « Il est recommandé d'utiliser un sel choisi aléatoirement pour chaque compte et d'une longueur d'au moins 128 bits. » — about the salt of stored password hashes, not about a password's strength | 33 |
| §4.8 | Coffres-forts (« Keepass [29] est un exemple ») : « permettent, entre autres, de générer des mots de passe longs et complexes (sans avoir besoin de les mémoriser ni même d'en prendre connaissance) » | 34 |
| R34 | « Il est recommandé d'utiliser un coffre-fort de mots de passe permettant facilement de générer des mots de passe robustes et différents pour chaque service » | 35 |

## NIST (United States): SP 800-63B-4

https://pages.nist.gov/800-63-4/sp800-63b.html (the page shows "Tue, 26 Aug 2025"; read 2026-12-09), titled
"NIST Special Publication 800-63B", section "Password
Authenticators" (§3.1.1.1, first quote) and "Password Verifiers" (§3.1.1.2, the others; subsection numbers inferred from
the headings' order), which NIST scopes to centrally verified passwords:

- "Passwords SHALL either be chosen by the subscriber or assigned randomly by the CSP."
- "Verifiers and CSPs SHALL require passwords that are used as a single-factor authentication mechanism to be a minimum
  of 15 characters in length." (eight for passwords used only within multi-factor authentication)
- "Verifiers and CSPs SHOULD permit a maximum password length of at least 64 characters."
- "Verifiers and CSPs SHALL NOT impose other composition rules (e.g., requiring mixtures of different character types)
  for passwords."

## Canadian Centre for Cyber Security: ITSAP.30.032

"Best practices for passphrases and passwords (ITSAP.30.032)", February 2024 (date modified 2024-02-19).
https://www.cyber.gc.ca/en/guidance/best-practices-passphrases-and-passwords-itsap30032 (read 2026-12-09).

| Section | Quote |
|---|---|
| Opening text, before the first heading | "For passwords, we recommend that you use a minimum of 12 characters." |
| Use passphrases | "Your passphrase should be at least 4 words and 15 characters in length." |
| Use passphrases | "A passphrase is a memorized phrase consisting of a sequence of mixed words with or without spaces." |
| Create complex passwords | "A password made up of lowercase and uppercase letters, as well as numbers and special characters, is more complex than a password containing only lowercase letters." |
| Password managers | "you can use a password manager to generate and track your many passwords." |
| Password managers | "Use a password manager to store passwords for your lower sensitivity accounts but not for sensitive accounts such as those with administrative privileges or banking credentials" |

Not stated: a maximum length, a word list, how a password should be drawn at random.

## Microsoft Windows LAPS: policy settings

"Configure policy settings for Windows LAPS", Microsoft Learn,
https://learn.microsoft.com/en-us/windows-server/identity/laps/laps-management-policy-settings (read 2026-12-09).
The page shows "Last updated on" 2025-07-01 (seen 2026-12-23); its hidden metadata says otherwise: `ms.date` 2025-06-26,
`updated_at` 2026-07-06. The app shows the displayed date only. Settings of the local administrator password that
Windows LAPS generates.

| Setting | Quote |
|---|---|
| PasswordComplexity | Values 1 to 8: "Large letters"; "Large letters + small letters"; "Large letters + small letters + numbers"; "Large letters + small letters + numbers + special characters"; "… (improved readability)"; "Passphrase (long words)"; "Passphrase (short words)"; "Passphrase (short words with unique prefixes)". "If not specified, this setting defaults to *4*." "We recommend that you always configure this setting to 4 (or a higher value if supported)." |
| PasswordLength | "**Minimum**: 8 characters", "**Maximum**: 64 characters", "If not specified, this setting defaults to 14 characters." |
| PassphraseLength | "**Minimum**: 3 words", "**Maximum**: 10 words", "If not specified, this setting defaults to 6 words." |

On the same page, under PasswordComplexity: "`PasswordComplexity` values 5 through 8 are only supported in Windows 11,
version 24H2, Windows Server 2025, and later releases."; under PassphraseLength: "`PassphraseLength` is only supported
in Windows 11, version 24H2, Windows Server 2025, and later releases." A preset modelled on LAPS passphrases matches
those releases only.

Not stated on the page: which word lists the passphrase values use, and what "improved readability" removes.

## Wi-Fi WPA2-Personal passphrase (IEEE 802.11i)

The rule is the "pass-phrase to PSK mapping" of IEEE Std 802.11i-2004 (Annex H.4.1 per Wikipedia's citation of the
standard, below). No edition of the standard itself has been read. The IEEE Xplore download pages refused this
session's automated fetches (observed 2026-12-09), and 802.11-2024 is the only edition offered free ("Access via the
IEEE Get Program"; the download asked for an IEEE account sign-in when tried, observed, not stated on the page), per
https://standards.ieee.org/ieee/802.11/10548/ (read 2026-12-09). 802.11-2020 is superseded and sold
(https://standards.ieee.org/ieee/802.11/7028/).

What has been read is the annex as quoted in a CWNP white paper: the first three rows below are a block introduced
"(from 802.11i)"; the formula follows "The formula used by the 802.11i standard for deriving a PSK from a passphrase is
as follows:"; the page 9 rows follow "Here, the following assumptions apply:". The paper: Devin
Akin, "802.11i Authentication and Key Management (AKM) White Paper", Planet3 Wireless / The CWNP Program, May 2005,
https://www.cwnp.com/uploads/802-11i_key_management.pdf (read 2026-12-09), pages 8–9:

| Quote (802.11i, through CWNP) | Page |
|---|---|
| "This clause defines a pass-phrase–to–PSK mapping that is the recommended practice for use with RSNAs." | 8 |
| "A pass-phrase typically has about 2.5 bits of security per character, so the pass-phrase mapping converts an n octet password into a key with about 2.5n + 12 bits of security." | 8 |
| "A key generated from a pass-phrase of less than about 20 characters is unlikely to deter attacks." | 8 |
| "PSK = PBKDF2(PassPhrase, ssid, ssidLength, 4096, 256)" | 8 |
| "A pass-phrase is a sequence of between 8 and 63 ASCII-encoded characters. The limit of 63 comes from the desire to distinguish between a pass-phrase and a PSK displayed as 64 hexadecimal characters." | 9 |
| "Each character in the pass-phrase must have an encoding in the range of 32 to 126 (decimal), inclusive." | 9 |

Wikipedia, "Wi-Fi Protected Access" (https://en.wikipedia.org/wiki/Wi-Fi_Protected_Access, read 2026-12-09) states the
same range, citing "IEEE Std. 802.11i-2004, Annex H.4.1". Both are secondary: a preset cites them as such until the
annex of a current edition (802.11-2024) is read. Kadbix's reading (an interpretation; the source only says a
pass-phrase "typically has about 2.5 bits of security per character"): the figure describes human-chosen pass-phrases,
not random ones.

## What follows for Kadbix (proposals; owner decisions on #135, #136)

- Generated passwords are not memorised; for those ANSSI writes « supérieure à 20 caractères par exemple ». The
  generator's default is above that: 21 characters, all groups, about 137 bits, **decided 2026-12-23 (owner, #136)**
  (docs/DECISIONS.md `generator.default_length`); it was 20 characters, about 131 bits.
- Strength labels: **decided 2026-12-09 (owner, #135)**: Kadbix's levels start at the bit figures of ANSSI's table 3
  (fair ≈ 65, strong ≈ 85, very strong ≥ 100; docs/DESIGN.md), replacing the earlier 40 / 60 / 80. This is Kadbix's
  reading: the table describes context sensitivity levels for passwords that are mainly (« surtout ») memorised, not
  strength labels.
- The "128 bits" figure in the guide is the salt length (R28), not a password target; for a password, ANSSI's highest
  level is ≥ 100 bits.

## Titles and dates shown in the app

As each document shows them itself, compared again with copies downloaded on 2026-12-23 (`GeneratorPresetTests` checks
the app against this table).

| Preset | Title | Date shown | Licence | Where the date is shown |
|---|---|---|---|---|
| ANSSI | Recommandations relatives à l'authentification multifacteur et aux mots de passe | 2021-10-08 | Licence Ouverte v2.0 | Cover, « 08/10/2021 » |
| NIST | NIST Special Publication 800-63B | 2025-08-26 | none stated | Top of the page, "Tue, 26 Aug 2025": a page stamp, not a publication date |
| CCCS | Best practices for passphrases and passwords (ITSAP.30.032) | 2024-02-19 | none stated | "Date modified", foot of the page |
| LAPS | Configure policy settings for Windows LAPS | 2025-07-01 | none stated | "Last updated on", top of the page (not the hidden metadata) |
| WPA2 | 802.11i Authentication and Key Management (AKM) White Paper | 2005-05 | none stated | Cover, "May 2005" |

## Generator presets (#136)

The options each preset button sets (`GeneratorPreset` in KDBXKit; `GeneratorPresetTests` compares them with this table
and every quote shown in the app with the quotes above). "4 groups" = upper case, lower case, digits, symbols, at least
one character of each, look-alikes kept. The hyphen between words is
Kadbix's choice; so is the EFF word list for the passphrases. The 4 groups are Kadbix's choice too for ANSSI (for a
password not memorised the guide gives a length only; the set it quotes, 90 characters, fixes table 3's examples), for
NIST, which forbids composition rules, and for WPA2, which allows them all.

| Preset | Password | Passphrase | Why these figures |
|---|---|---|---|
| ANSSI | 21 characters, 4 groups | none | §4.2, not memorised: « supérieure à 20 caractères par exemple », so the first length above 20; no word count in the quotes |
| NIST | 15 characters, 4 groups | none | Minimum for a single-factor password; no word count in the quotes |
| CCCS | 12 characters, 4 groups | 4 words, `-` | Minimums; four EFF words of 3 letters and three hyphens already make the 15 characters asked |
| LAPS | 14 characters, 4 groups | 6 words, `-` | Windows LAPS defaults, with the complexity (4) Microsoft recommends: settings of a product, not a general recommendation |
| WPA2 | 20 characters, 4 groups | none | Not a recommended length: 20 comes from the warning on pass-phrases "of less than about 20 characters" (802.11i, through CWNP). Within 8 to 63, and the 94 characters of the 4 groups are all within 32 to 126: none left out. Secondary source, said so in the app; #148 still has to quote the standard |

## Not read yet (to read before a preset cites them)
The pass-phrase annex of IEEE 802.11-2024 (free through IEEE GET with an IEEE account; the owner can download it), to
replace the secondary quotes above; the word lists behind Windows LAPS passphrases.
