# Translations

| Language | File | State |
|---|---|---|
| French | `Localizable.xcstrings` | the owner vouches for it (native) |
| English | `Localizable.xcstrings` (the keys) | the owner vouches for it (C1-C2) |
| Spanish `es` | [es.json](es.json) | 🟠 **needs a native reader** |
| Simplified Chinese `zh-Hans` | [zh-Hans.json](zh-Hans.json) | 🟠 **needs a native reader** |
| Hindi `hi` | [hi.json](hi.json) | 🟠 **needs a native reader** |
| Modern Standard Arabic `ar` | [ar.json](ar.json) | 🟠 **needs a native reader** |

The four files were written by a language model (Claude Opus 5.6), then translated back into English by another one
(Claude Sonnet) that had not seen the English; every warning about lost changes or a permanent deletion was compared one
by one, twice (#305). No native speaker has read them: the app says so when one of these languages is chosen
(`AppLanguage.credit`). Once a native speaker has, change the state here and the credit there.

## Correct or add a language

1. Edit `docs/l10n/<language>.json` (English text on the left, translation on the right). Keep each `%@`: a name, a
   number or a file goes there. If two must change places, number them: `%2$@`, `%1$@`.
2. `python3 scripts/translations.py apply` writes the files into the String Catalogs and lists what is missing
   (`check` lists only). A translation without its `%@` is refused.
3. A new language also goes in the project's `knownRegions`; a right-to-left one in `RIGHT_TO_LEFT` in the script.

Do not edit these four languages in Xcode: the next `apply` would write the file's text again.

## Choices

- **Said as an iPhone app says it**, not word for word. Apple's own words for Apple's things (Settings, Files, tap,
  Face ID), KeePass's for KeePass's (entry, group, key file, recycle bin).
- **Not translated**: Kadbix, KeePass, KDBX, iCloud Drive (except where Apple does), GitHub, Windows LAPS, ANSSI, NIST,
  CCCS, and the texts quoted by the generator's recommendations.
- **Numbers of things**: the app passes a formatted number as text (`%@`), so the catalog cannot choose a plural form.
  Spanish always gets the plural (one is a string of its own, and lengths start above two), Chinese and Hindi do
  not need one here, and Arabic, which has six, writes « عدد الأحرف: 20 » ("number of characters: 20"), right for
  every number.
- **Arabic**: the script isolates each value (not in the name proposed for an import, which is stored in the vault: `STORED`), so that a user name, a URL or a file name keeps its direction; a list of
  characters such as « (A–Z) » is written between U+2066 and U+2069 in `ar.json`, invisible: keep them.

## Glossary

| English | Spanish | Simplified Chinese | Hindi | Arabic |
|---|---|---|---|---|
| vault | bóveda | 密码库 | वॉल्ट | خزنة |
| entry | entrada | 条目 | एंट्री | إدخال |
| group | grupo | 群组 | समूह | مجموعة |
| top group | grupo principal | 顶层群组 | मुख्य समूह | المجموعة الرئيسية |
| key file | archivo llave | 密钥文件 | कुंजी फ़ाइल | ملف المفتاح |
| password | contraseña | 密码 | पासवर्ड | كلمة السر |
| passphrase | frase de contraseña | 密码短语 | पासफ़्रेज़ | عبارة مرور |
| recycle bin | papelera | 回收站 | रीसाइकल बिन | سلة المحذوفات |
| lock / unlock | bloquear / desbloquear | 锁定 / 解锁 | लॉक / अनलॉक करें | قفل / فتح القفل |
| delete for good | eliminar definitivamente | 永久删除 | हमेशा के लिए डिलीट करें | حذف نهائيًا |
| discard (changes) | descartar | 放弃 | ख़ारिज करें | تجاهل |
| save | guardar | 保存 | सहेजें | حفظ |
| backup | copia de seguridad | 备份 | बैकअप | نسخة احتياطية |
| tag | etiqueta | 标签 | टैग | وسم |
| clipboard | portapapeles | 剪贴板 | क्लिपबोर्ड | الحافظة |
| preset | preajuste | 预设 | प्रीसेट | إعداد مسبق |
| Settings (Apple) | Ajustes | 设置 | सेटिंग | الإعدادات |
| Files (Apple) | Archivos | 文件 | फ़ाइल | الملفات |
| tap | tocar | 轻点 | टैप करें | اضغط على |
| Address the reader | tú | 你 | आप | second person singular |
