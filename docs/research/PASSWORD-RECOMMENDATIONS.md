# Password recommendations: what official guides say

Research for the generator's presets and strength landmarks (#136, #135; owner feedback F13, F14). Every figure below is
quoted from its source, read on the date given; nothing is paraphrased as a quote. Sources not yet read are listed at
the end.

## ANSSI (France): guide ANSSI-PG-078, version 2.0, 08/10/2021

"Recommandations relatives à l'authentification multifacteur et aux mots de passe", ANSSI with the CNIL.
https://messervices.cyber.gouv.fr/documents-guides/anssi-guide-authentification_multifacteur_et_mots_de_passe.pdf
(read 2026-12-09). Licence: "Il constitue une production originale de l'ANSSI placée sous le régime de la « Licence
Ouverte v2.0 » publiée par la mission Etalab" — reusable "sous réserve de mentionner sa paternité (source et date de la
dernière mise à jour)" (page 1).

| Ref | Quote | Page |
|---|---|---|
| §4.2 | « La robustesse d'un mot de passe est généralement mesurée au moyen de l'entropie, exprimée en bits. » | 27 |
| R21 | « Il est recommandé de définir une longueur minimale pour les mots de passe lors de leur création en fonction du niveau de sécurité visé par le système d'information. » | 28 |
| Table 3 | Jeu de 90 caractères (« minuscules, majuscules, chiffres et certains caractères spéciaux ») : faible à moyen, entre 9 et 11 caractères, ≈ 65 bits ; moyen à fort, entre 12 et 14, ≈ 85 bits ; fort à très fort, au moins 15, ≥ 100 bits | 28 |
| §4.2 | « Pour ceux ne devant pas être mémorisés, il est recommandé que la longueur minimale soit très grande (supérieure à 20 caractères par exemple). » | 28 |
| §4.2 | Phrases de passe : « choisir aléatoirement un certain nombre de mots parmi un corpus déterminé (comme le dictionnaire de la langue française). À entropie égale, les phrases de passe sont souvent bien plus longues que les mots de passe « classiques » » | 29 |
| R22 | « il est recommandé de ne pas fixer de limite à la longueur maximale d'un mot de passe » | 29 |
| R28 | « Il est recommandé d'utiliser un sel choisi aléatoirement pour chaque compte et d'une longueur d'au moins 128 bits. » — about the salt of stored password hashes, not about a password's strength | 33 |
| §4.8 | Coffres-forts (« Keepass [29] est un exemple ») : « permettent, entre autres, de générer des mots de passe longs et complexes (sans avoir besoin de les mémoriser ni même d'en prendre connaissance) » | 34 |
| R34 | « Il est recommandé d'utiliser un coffre-fort de mots de passe permettant facilement de générer des mots de passe robustes et différents pour chaque service » | 35 |

## NIST (United States): SP 800-63B-4

https://pages.nist.gov/800-63-4/sp800-63b.html (page timestamp 26 Aug 2025; read 2026-12-09), §3.1.1 and §3.1.1.2:

- "Passwords SHALL either be chosen by the subscriber or assigned randomly by the CSP."
- "Verifiers and CSPs SHALL require passwords that are used as a single-factor authentication mechanism to be a minimum
  of 15 characters in length." (eight for passwords used only within multi-factor authentication)
- "Verifiers and CSPs SHOULD permit a maximum password length of at least 64 characters."
- "Verifiers and CSPs SHALL NOT impose other composition rules (e.g., requiring mixtures of different character types)
  for passwords."

## What follows for Kadbix (proposals; owner decisions on #135, #136)

- Generated passwords are not memorised: ANSSI's "> 20 characters" applies; the generator's default (20 characters, all
  groups, about 131 bits) meets it at 20 and beyond.
- Strength labels: Kadbix's thresholds (weak < 40, fair < 60, strong < 80, very strong ≥ 80 bits; docs/DESIGN.md) are
  lower than ANSSI's table 3 (≈ 65, ≈ 85, ≥ 100 bits). Aligning them on ANSSI is a product decision.
- The "128 bits" figure in the guide is the salt length (R28), not a password target; for a password, ANSSI's highest
  level is ≥ 100 bits.

## Not read yet (to read before a preset cites them)
Canadian Centre for Cyber Security; Microsoft Windows LAPS passphrase settings; Wi-Fi WPA2 passphrase rules (IEEE
802.11i).
