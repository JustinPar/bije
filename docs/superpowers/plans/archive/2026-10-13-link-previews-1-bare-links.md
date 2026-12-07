# Liens sans `http(s)://` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `www.exemple.fr` et `exemple.fr/page` deviennent des liens cliquables (ouverts en `https://`) dans les messages, sur iPhone/Mac, web et Android (#121, partie 1, ex-#78).

**Architecture:** Les trois analyseurs de markdown en ligne gagnent une branche « lien sans schéma » juste après la branche `http(s)://` existante. Mêmes règles partout, mêmes cas de test, lus dans `contract/cases/links.json`. Rien côté serveur, pas de changement d'API, le texte stocké ne change pas.

**Tech Stack:** Swift (BijeKit, XCTest), TypeScript (Vitest), Kotlin (JUnit).

**Spec:** `docs/superpowers/specs/2026-10-13-link-previews-design.md` (section 2, règles exactes)

## Global Constraints

- Worktree `../bijesender-links`, branche `feat/bare-links` (depuis `origin/develop`).
- Règles : spec section 2, sans écart. Liste de TLD exacte : `com org net fr eu be ch ca io dev app info me co ai uk de`.
- Un lien sans schéma n'est **pas** une mise en forme : `formatted` ne change pas (comme un lien `http(s)://` nu).
- Le texte affiché reste le texte tapé ; le lien vaut `https://` + ce texte.
- Code, commentaires, commits en anglais. Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

- Adresse e-mail (`jean.dupont@exemple.fr`) : jamais de lien, ni sur le domaine.
- Noms de fichiers et versions (`README.md`, `v1.2`, `node.js`) : jamais de lien.
- Lien dans du gras ou de l'italique (`**www.exemple.fr**`) : lien sans les marqueurs.
- Ponctuation française après un lien (`exemple.fr :`, `exemple.fr.`) : exclue du lien.
- Texte accentué (`café.fr`) : pas de lien partiel (`fé.fr` ou `é.fr`).

---

### Task 1: iPhone/Mac (BijeKit)

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/InlineMarkdown.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/InlineMarkdownTests.swift`

- [ ] Test qui lit `contract/cases/links.json` (chemin trouvé depuis `#filePath` comme `Support/Fixtures.swift`, mais dossier `contract/cases`) et, pour chaque cas, compare la liste `(text, link.absoluteString)` des spans qui ont un lien (spans consécutifs de même lien fusionnés) à `links`. Le lancer : échec attendu.
- [ ] Dans `Scanner.parse`, après la branche `bareURL`, une branche `schemelessURL(index, end)` quand `style.link == nil` et que le caractère est une lettre ou un chiffre ASCII. Elle renvoie `(fin, URL)` selon la spec ; l'URL est `URL(string: "https://" + texte)` avec un hôte non vide.
- [ ] `swift test` (dans `ios/BijeKit`) vert ; mettre à jour le commentaire de tête de `InlineMarkdown`.

### Task 2: Web

**Files:**
- Modify: `web/src/lib/logic/markdown.ts`
- Test: `web/src/lib/logic/markdown.test.ts`

- [ ] Même test, fichier lu avec `readFileSync(new URL('../../../../contract/cases/links.json', import.meta.url))`. Échec attendu.
- [ ] Même branche dans le `Scanner`, après `bareURL` ; l'URL est la chaîne `https://` + texte, validée par `new URL(...)` avec `hostname` non vide.
- [ ] `cd web && npm test && npm run check` verts ; commentaire de tête mis à jour.

### Task 3: Android (kit)

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/presentation/InlineMarkdown.kt`
- Test: `android/kit/src/test/java/com/riento/bije/kit/presentation/InlineMarkdownTest.kt`

- [ ] Même test ; dossier : `File(System.getProperty("bije.contractFixtures")).parentFile.resolve("cases/links.json")` (propriété déjà fournie aux tests du kit). Échec attendu.
- [ ] Même branche après `bareUrl` ; URL `https://` + texte, validée par `java.net.URI` avec un hôte non nul.
- [ ] `cd android && ./gradlew :kit:testDebugUnitTest` vert (JDK : `/Applications/Android Studio.app/Contents/jbr/Contents/Home`).

### Task 4: Docs et PR

- [ ] `docs/fonctionnalites.md` : ligne « Liens sans `http(s)://` reconnus (`www.exemple.fr`, `exemple.fr/page`) », ✅ sur iPhone, Mac, web, Android, « sans objet » serveur (reconnaissance à l'affichage). Espaces insécables U+00A0 avant `:` `;` `?` `!`.
- [ ] PR vers `develop` citant #121 (partie 1), avec une phrase BIJE.
