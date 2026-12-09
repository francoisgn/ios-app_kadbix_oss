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

https://pages.nist.gov/800-63-4/sp800-63b.html (page timestamp 26 Aug 2025; read 2026-12-09), section "Password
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
| Introduction | "For passwords, we recommend that you use a minimum of 12 characters." |
| Use passphrases | "Your passphrase should be at least 4 words and 15 characters in length." |
| Use passphrases | "A passphrase is a memorized phrase consisting of a sequence of mixed words with or without spaces." |
| Create complex passwords | "A password made up of lowercase and uppercase letters, as well as numbers and special characters, is more complex than a password containing only lowercase letters." |
| Password managers | "you can use a password manager to generate and track your many passwords." |
| Password managers | "Use a password manager to store passwords for your lower sensitivity accounts but not for sensitive accounts such as those with administrative privileges or banking credentials" |

Not stated: a maximum length, a word list, how a password should be drawn at random.

## Microsoft Windows LAPS: policy settings

"Configure Policy Settings for Windows LAPS", Microsoft Learn,
https://learn.microsoft.com/en-us/windows-server/identity/laps/laps-management-policy-settings (page metadata updated
2026-07-06; read 2026-12-09). Settings of the local administrator password that Windows LAPS generates.

| Setting | Quote |
|---|---|
| PasswordComplexity | Values 1 to 8: "Large letters"; "Large letters + small letters"; "Large letters + small letters + numbers"; "Large letters + small letters + numbers + special characters"; "… (improved readability)"; "Passphrase (long words)"; "Passphrase (short words)"; "Passphrase (short words with unique prefixes)". "If not specified, this setting defaults to *4*." "We recommend that you always configure this setting to 4 (or a higher value if supported)." |
| PasswordLength | "**Minimum**: 8 characters", "**Maximum**: 64 characters", "If not specified, this setting defaults to 14 characters." |
| PassphraseLength | "**Minimum**: 3 words", "**Maximum**: 10 words", "If not specified, this setting defaults to 6 words." |

Not stated on the page: which word lists the passphrase values use, and what "improved readability" removes.

## Wi-Fi WPA2-Personal passphrase

The rule is in IEEE Std 802.11i-2004, Annex H.4.1, which is paywalled and has not been read. A secondary source,
Wikipedia, "Wi-Fi Protected Access", https://en.wikipedia.org/wiki/Wi-Fi_Protected_Access (read 2026-12-09):
"This key may be entered either as a string of 64 hexadecimal digits, or as a passphrase of 8 to 63 printable ASCII
characters." Its footnote 26: "Each character in the passphrase must have an encoding in the range of 32 to 126
(decimal), inclusive. (IEEE Std. 802.11i-2004, Annex H.4.1)" and "The space character is included in this range."
A preset may rely on it only as Wikipedia's citation of the standard, said as such, until the annex is read.

## What follows for Kadbix (proposals; owner decisions on #135, #136)

- Generated passwords are not memorised; for those ANSSI writes « supérieure à 20 caractères par exemple ». The
  generator's default (20 characters, all groups, about 131 bits) sits on that boundary: whether to raise it is the
  owner's call.
- Strength labels (an interpretation, not a mapping ANSSI makes): Kadbix's thresholds (weak < 40, fair < 60, strong < 80,
  very strong ≥ 80 bits; docs/DESIGN.md) are lower than the bit figures of ANSSI's table 3 (≈ 65, ≈ 85, ≥ 100), which
  describe context sensitivity levels for passwords that are mainly (« surtout ») memorised. Using them as strength labels is a product decision.
- The "128 bits" figure in the guide is the salt length (R28), not a password target; for a password, ANSSI's highest
  level is ≥ 100 bits.

## Not read yet (to read before a preset cites them)
IEEE Std 802.11i-2004 Annex H.4.1 (or 802.11-2020), for the WPA2 passphrase rule above; the word lists behind Windows
LAPS passphrases.
