# Logique de BijeKit à reprendre dans le client web

Relevé du 2026-10-06 (code de `ios/BijeKit/Sources/BijeKit`, tests dans `ios/BijeKit/Tests/BijeKitTests`), pour le client web (#68). Le web reprend ces règles telles quelles ; ses tests reprennent les cas listés ici. `LocalAlert` n'existe encore que sur la branche `feat/mac-2`.

## 1. Markdown (`MarkdownDocument.swift`, `InlineMarkdown.swift`)

Blocs, ligne par ligne, seulement en début de ligne (pas d'espace avant). Séparateurs de ligne : tout saut (`\n`, `\r\n`, U+2028, U+2029), gardés tels quels.
- Titre : `# `, `## `, `### ` + contenu non vide → niveaux 1 à 3. `#### x`, `#`, `# `, `#hashtag` : paragraphe.
- Citation : `> ` + contenu non vide ; lignes consécutives = un bloc (jointes par leurs séparateurs, analyse en ligne sur le texte joint). `>x` n'en est pas une.
- Puces : `- `, `* `, `+ ` + contenu non vide ; marqueur `•`. `* item*` = puce de texte `item*`.
- Numéros : 1 à 9 chiffres ASCII, `.` ou `)`, espace, contenu non vide ; marqueur tel que tapé (`1.`, `2)`). Pas des listes : `1.5`, `1.pas`, `mot1. suite`, `1. `.
- Code : ligne qui commence par ```` ``` ```` suivie seulement de lettres, chiffres ou `+-_#.` (= langue). Fermeture : ligne exactement ```` ``` ````. Contenu brut. Clôture absente : la ligne d'ouverture et tout ce qui suit forment un seul paragraphe brut, qui absorbe le paragraphe juste avant. ```` ```pas un bloc ```` n'en est pas un.
- Paragraphes : le reste ; lignes consécutives jointes par leurs séparateurs. Si le document a au moins un bloc qui n'est pas un paragraphe, chaque paragraphe perd ses lignes vides de début et de fin, et un paragraphe devenu vide disparaît. Un document fait seulement de paragraphes garde chaque caractère.

En ligne (jamais à cheval sur un saut de ligne, pas d'échappement par `\`) :
- `**x**` gras ; `*x*`, `_x_`, `__x__` italique ; `~~x~~` barré ; `~` seul : rien.
- Ouverture : caractère suivant non blanc, caractère précédent ni lettre ni chiffre. Fermeture : même marqueur, même ligne, au moins un caractère dedans, caractère avant la fermeture non blanc, caractère après ni lettre ni chiffre (ou fin). Pour les marqueurs d'un caractère, la fermeture n'est pas la moitié d'un double (ni le suivant ni le précédent n'est le marqueur).
- Code : accent grave non précédé de lettre ou chiffre, fermé par un accent grave sur la même ligne non suivi de lettre ou chiffre, au moins un caractère. Contenu brut. ``` `` ``` reste du texte. ``l`ami`` reste du texte ; ``j`ai `vu` l`autre`` donne un code `vu`.
- Lien `[texte](url)` : texte non vide, sans saut ni `[` ; `(` collé à `]` ; URL sans blanc, parenthèses équilibrées, commençant par `http://` ou `https://` (casse ignorée) avec un hôte. Texte analysé récursivement, pas de lien dans un lien.
- URL nue : `http://` ou `https://` non précédé de lettre ou chiffre, jusqu'au prochain blanc ; puis retirer à la fin `.,;:!?'"` ou un `)` tant qu'il y a plus de `)` que de `(` ; au moins un caractère après le schéma, hôte valide.
- `hasFormatting` : un bloc autre que paragraphe, ou une construction en ligne. **Une URL nue seule ne compte pas.**
- `plainText` : blocs joints par `\n` ; puce = `marqueur + " " + texte` ; code = brut ; lien = son texte.

Mentions dans le Markdown : surlignées par-dessus le rendu (une mention en gras reste en gras), cherchées dans le texte rendu ; une mention qui chevauche du code est ignorée ; couleur d'accent sur une bulle reçue normale, soulignée sur ma bulle. `mentionNames` = tous les membres, moi compris.

Cas de test : voir `MarkdownDocumentTests.swift` et `InlineMarkdownTests.swift`, dont : `"c'est ~~faux~~ vrai"` ; ``"tape `ls *.txt_` puis"`` → code `ls *.txt_` ; `https://fr.wikipedia.org/wiki/Paris_(France), ok` garde la `)` ; textes à garder tels quels (sans mise en forme) : `snake_case_word`, `2 * 3 * 4`, `**pas fermé`, `~x~`, `C:\Users\moi\a_b`, `3 > 2`, `1.5`, `-5`, `bisous :-*`, ``` `` ```, `[lien](exemple.fr)`, `[x](javascript:alert(1))`, `[x](ftp://a.fr)`, `[](https://x.fr)`, `[a] (https://x.fr)`, `#hashtag`, `##`, `>pas de citation`, `-pas une liste`, `+33 6 12`, `12h30 : 2) ok`, ```` ```pas un bloc ````, `http://`, `xhttps://x.fr`, `*`, `- `, `> `, `# `, `1. `, `mot1. suite` ; `"> un\n> **deux**\nfin"` → citation puis paragraphe `fin` ; `"# Titre\r\n\r\nTexte\n \nsuite\n\n## Deux\n"` → titre, paragraphe `"Texte\n \nsuite"`, titre ; `plainText` → `"Titre\ncité\n• un\n2. deux\ncode **brut**\nlien x y"`.

## 2. Mentions (`Mentions.swift`, miroir de `server/src/mentions.rs`)

`ranges(text, names)` : noms vides retirés, triés du plus long au plus court ; pour chaque `@` non précédé d'un caractère de mot (lettre, chiffre ou `_`), essayer chaque nom (casse ignorée) juste après le `@` ; la fin doit être la fin du texte, un caractère qui n'est pas de mot, ou un `.` suivi de la fin ou d'un caractère qui n'est pas de mot. Le plus long gagne ; la plage inclut le `@`.

Composeur : 5 suggestions au plus ; requête = texte après le dernier `@` (rien si le `@` suit un caractère de mot, si la requête contient un saut de ligne ou dépasse 40 caractères) ; suggestion si requête vide, ou nom (casse et accents ignorés) qui commence par la requête, ou un de ses mots qui commence par elle ; « ia » en premier quand il correspond, puis ordre alphabétique ; `complete` remplace la requête par `@Nom `.

Tests (noms `Léa, Marie, Marie Claire, Tom, ia`) : `@Léa tu viens ?` → `@Léa` ; `salut @léa et @TOM!` → les deux ; `demande à @ia.` → `@ia` ; `(@Tom)` → `@Tom` ; `@Marie Claire et @Marie` → les deux ; `@Marie Clairement` → `@Marie` ; `bob@tom.fr`, `@Tommy`, `@ian` → rien.

## 3. Regroupement des bulles (`MessageLayout.swift`)

Deux messages consécutifs (ordre chronologique) sont dans la même série si : aucun n'est système, même auteur, `0 <= écart < 120 s`, même jour. Nom de l'auteur sur la première bulle de la série, avatar sur la dernière. Séparateur de jour quand le message précédent est un autre jour (ou absent).

## 4. Textes et dates (`MessageText.swift`, `DateLabels.swift`, `Queries.swift`)

- « écrit… » : bot seul `ia réfléchit…` ; 1 nom `X écrit…` ; 2 `X et Y écrivent…` ; 3 et plus `Plusieurs personnes écrivent…` (« ia » compte comme un nom s'il écrit avec d'autres). Points de suspension = un caractère `…`.
- Aperçu : supprimé `Message supprimé` ; système = texte brut ; image `📷 Photo` ou `📷 ` + texte ; sinon `plainText`. Dans la liste : `Toi : texte` pour moi, `Nom : texte` dans un groupe, texte seul sinon ; jamais de préfixe pour une ligne système.
- Dates (fr-FR) : heure `HH:mm` ; jour `Aujourd'hui`, `Hier`, sinon `Lundi 28 septembre` (+ année si autre année, première lettre en majuscule) ; liste : aujourd'hui `HH:mm`, hier `Hier`, 2 à 6 jours le jour de la semaine en minuscule, sinon `dd/MM/yyyy`. Sourdine : `Jusqu'à 22:05`, `Jusqu'à demain, 06:05`, `Jusqu'au 7 octobre, 14:00`.
- `1 membre` / `n membres`.

## 5. Lu et non-lu

- Accusé de lecture sur mes messages envoyés : public = autres membres humains (le bot exclu) arrivés au plus tard à l'envoi du message (`joined_at <= created_at`, depuis le 2026-10-14, spec `2026-10-14-read-by-design.md`) ; lecteurs = ceux dont `last_read_seq >= seq` ; « Lu » quand tous, « Lu par n » sinon (n > 0). « Qui a lu » liste ce même public.
- Non-lus d'une conversation : `max(0, last_seq - mon last_read_seq)`, conversations en sourdine comprises ; plus de 99 → `99+`.
- Barre « n messages non lus » : au-dessus du plus ancien message d'un autre avec `last_read_seq < seq <= last_seq à l'ouverture` ; affichée seulement si le plus petit `seq` chargé est `<= last_read_seq + 1` ; libellé `1 message non lu` / `n messages non lus`.

## 6. Notification locale (`LocalAlert.swift`, branche `feat/mac-2`)

Rien si : auteur = moi, système, supprimé, plus vieux que 120 s ; ou conversation en sourdine sans mention de moi (mention valable seulement d'un humain). Titre : `X te mentionne dans G`, `X te mentionne`, `X dans G`, `X` (G seulement pour un groupe titré). Texte : image `📷 Photo` ; plus de 180 caractères → 180 premiers + `…` ; sinon le texte brut.

## 7. Synchronisation (`SyncEngine.swift`, `Store+Events.swift`)

- `sync_reset` : vider le miroir (garder les envois en attente), curseur 0. Au plus 2 réinitialisations par appel.
- Snapshot : supprimer les conversations absentes ; remplacer utilisateurs et membres ; ajouter les messages (l'historique plus ancien déjà chargé reste) ; remplacer les réactions des messages du snapshot.
- Événements dans l'ordre des id. Un événement sur une conversation inconnue (sans `conversation.updated` dans le même lot) : tout annuler et refaire depuis 0 sans vider.
- `message.updated` et `reaction.set` : seulement si le message est connu. `read.updated` : jamais en arrière. `member.removed` de moi : supprimer la conversation. Types inconnus, `folders.changed`, `quick_reactions.changed` : rien (relire `GET /quick-reactions` après ce dernier).
- Un message reçu avec un `client_id` remplace mon envoi en attente du même `client_id`.

## 8. File d'envoi (`Outbox.swift`)

- `client_id` = UUID en minuscules, réutilisé à chaque essai. Statuts : en attente, échec, envoyé.
- Vidage dans l'ordre : photo d'abord téléversée une seule fois (`purpose=message`, le `media_id` est gardé), puis le message.
- Erreur définitive (4xx sauf 401, 408, 429 ; 413 compris) : échec, on passe au suivant. Autre erreur (réseau, 5xx, 401, 408, 429) : on arrête et on garde la file intacte. **Pas de minuterie** : vidage après une synchro, une reconnexion ou un nouvel envoi.
- « Réessayer » repasse un échec en attente, en fin de file ; « Supprimer » l'enlève.

## 9. Titres, bot, avatars

- Groupe : titre ou `Groupe`. Conversation à deux : nom de l'autre membre (le bot compris : `ia`), sinon `Conversation`.
- Bot : `kind == "bot"`, id `00000000-0000-4000-8000-000000000001`, nom `ia`, avatar icône étincelles, badge `IA` à côté de son nom.
- Initiales : deux premiers mots, première lettre de chacun, en majuscules ; vide → `?`. Groupe sans photo : icône deux personnes.
- Couleur du nom dans un groupe : FNV-1a 32 bits de l'id en minuscules (base 2166136261, premier 16777619, sur les octets UTF-8), `hash % 8` dans : `#C62828`/`#FF8A80`, `#B45309`/`#FFB74D`, `#2E7D32`/`#81C784`, `#00796B`/`#4DB6AC`, `#1565C0`/`#64B5F6`, `#4527A0`/`#9FA8DA`, `#8E24AA`/`#CE93D8`, `#AD1457`/`#F48FB1` (clair/sombre).

## 10. Réactions rapides (`QuickReactions.swift`)

Par défaut `👍 ❤️ 😂 😮 😢 🙏`, 8 au plus. Ordre : ma liste pour cette conversation > liste du groupe (`quick_reactions` de la conversation) > ma liste générale (`global`) > défaut. Une liste vide compte comme absente.

## 11. Enregistrer une photo (`SavedPhoto.swift`, #93)

Seul un message photo non supprimé, avec un `media_id`, propose « Enregistrer la photo » (et seulement s'il a un menu). Fichier `Bije-AAAA-MM-JJ-HHMMSS.jpg`, date du message en heure locale (le moment de l'enregistrement pour une photo de profil). Les octets sont ceux de `GET /media/{id}`, sans recompression. Web : `savedPhotoName` et `MenuActions.save` dans `web/src/lib/logic/menu.ts`.

## 12. Photos déjà enregistrées, geste et enregistrement automatique (`SavePhotos`, spec `2026-10-20-media-links-files-design.md`)

Cas partagés : `contract/cases/save_photos.json`. « Déjà enregistrée » est propre à l'appareil (table locale, ou stockage du navigateur, par compte). Le menu propose « Enregistrer la photo » sur un message photo (GIF compris) non supprimé, avec un `media_id`, pas encore enregistré ici. Glisser vers la gauche enregistre quand le menu le propose et que la photo n'est pas de moi ; sinon c'est « Qui a lu ». Enregistrement automatique (téléphones seulement) : le choix de la conversation (`auto_save_photos_overrides`), sinon `auto_save_photos` du compte ; une photo fixe (pas animée), d'un autre, reçue par la synchronisation, pas encore enregistrée. Le web n'utilise que la règle du menu.

## Points d'attention pour le portage

- Dates : `Intl.DateTimeFormat('fr-FR')` avec un fuseau explicite dans les tests (`Europe/Paris`).
- Longueurs (180 caractères, 40 caractères) : compter en graphèmes (`Intl.Segmenter`), pas avec `.length`.
- Sauts de ligne : `\r\n`, `\n`, `\r`, U+2028, U+2029.
