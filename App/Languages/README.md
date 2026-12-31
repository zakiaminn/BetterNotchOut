# Translations

BetterNotchOut is written in English. Every other language is one file in this folder, named after its code: `de.json`, `ar.json`, `pt-BR.json`.

The app comes in English only for now. The other languages were translated by a machine, and nobody who speaks them has read them yet, so they stay in the source. If you speak one, you can change that: read its file and correct what's wrong.

[`shipped.txt`](shipped.txt) says which languages are in the app. Once somebody has read a language, its code goes on that list, and nothing else has to change.

## Correct something

1. Find the English text in your language's file and change what's on the right side of it. Leave the English text on the left as it is.
2. Open a pull request. GitHub can do both in the browser, with the pencil above the file.

Some texts have placeholders: `%@` stands for a word, `%lld` for a number. Keep all of them. If your language needs another order, number them: `%2$@ (%1$lld)`.

If the English text ends in "password", its translation is on the next line. Leave it there: on one line, tools that look for passwords in source code take it for a real one.

## Numbers

If a text changes with its number, write one text for each form your language has. `other` is always needed:

```json
"%lld songs": { "one": "%lld Lied", "other": "%lld Lieder" }
```

The forms are `zero`, `one`, `two`, `few`, `many` and `other`, as the [Unicode plural rules](https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html) define them. If another placeholder than the first one is the number that counts, add `"argument": 2`.

## One English text, two meanings

A translation in `texts` is used everywhere. If a text means something else in one place, add it under `modules` with the name of the folder in `Packages/Features/Sources` that it's in:

```json
"modules": { "Calls": { "Open": "Offen" } }
```

## Add a language

```bash
Scripts/languages.py todo fr > App/Languages/fr.json
```

This writes all English texts with empty translations. Fill them in, and add these two lines at the top:

```json
"language": "fr",
"origin": "people",
```

`origin` is `machine` for a translation that nobody has checked.

## Check it

```bash
Scripts/languages.py check
```

It finds missing placeholders and texts that aren't in the app any more. Texts without a translation stay English, so a file doesn't have to be complete.

To see your language in the app, add its code to `shipped.txt`, [build the app](../../CONTRIBUTING.md#building-from-source) and choose the language in Settings → General → Language & Time. `infoPlist` has the reasons macOS shows when it asks for a permission.
