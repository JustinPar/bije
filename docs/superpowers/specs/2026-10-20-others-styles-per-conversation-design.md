# Styles des autres : masqués par défaut, réglables par conversation

Date : 2026-10-20. Statut : décidé sur demande directe (« settings must be available at conversation level, like
emojis. So 2 levels : global then conversation. And global must be disabled by default »), livré sans plan séparé,
serveur et quatre clients dans une même PR. Suite de « Style de ses bulles » (#11) et « Masquer les styles des
autres » (#32).

## Objectif

Les couleurs et la police que chacun choisit pour ses bulles (#11) ne s'imposent plus aux autres : par défaut, on
voit les bulles des autres avec le style de l'app. Chacun peut les afficher partout (Réglages) ou seulement dans
certaines conversations, et inversement les masquer dans une conversation précise, comme les réactions rapides.

## Décisions

1. **Deux niveaux, le plus précis d'abord** : (1) mon choix pour cette conversation, (2) mon réglage général
   « Afficher les styles des autres » (`show_others_styles`). Pas de niveau « groupe » réglé par un admin, à
   l'inverse des réactions rapides : c'est une préférence de lecture, personne ne l'impose aux autres.
2. **Réglage général désactivé par défaut.** Un nouveau compte part avec `show_others_styles = false`. La migration
   `0029_others_styles_per_conversation.sql` remet aussi **tous les comptes existants** à `false` : la colonne ne
   distingue pas un choix de l'ancien défaut (`true`), et garder `true` pour tout le monde n'aurait rien changé.
   Ceux qui avaient choisi de les voir les réactivent en un geste. Les apps qui ne connaissent pas encore les
   serveurs à jour (réglages inconnus) prennent aussi `false`.
3. **Mes propres bulles gardent toujours mon style**, quel que soit le niveau (inchangé). Le texte sous l'éditeur
   de style ne promet plus « Tout le monde verra tes messages avec ce style ».
4. **Le choix par conversation est à moi seul** : il voyage dans `GET /settings`, jamais chez les autres membres.
   Il vaut pour une conversation directe comme pour un groupe. Quitter un groupe le cache (pas listé) ; supprimer
   son compte l'efface.
5. **Trois choix dans les infos de la conversation**, ligne « Styles des autres » de la zone « Groupe » (ou
   « Conversation » à deux), juste après « Réactions rapides › » (spec
   `2026-10-20-conversation-settings-redesign-design.md`) : « Comme dans Réglages (masqués|affichés) »,
   « Affichés », « Masqués ». Le premier supprime le choix (retour au réglage général) ; le libellé rappelle ce
   que donne le réglage général. La ligne est masquée tant que `GET /settings` n'a pas répondu, et quand sa
   réponse n'a pas le champ `conversations` (serveur plus ancien que le choix par conversation).
6. **L'ancien choix gardé sur un appareil** (avant #32) est oublié, jamais envoyé, dès que le serveur a répondu
   à `GET /settings`. Après la remise à zéro de la migration, un `true` du serveur est forcément un choix fait
   depuis sur un appareil : l'ancienne valeur locale ne doit pas l'écraser. Face à un serveur sans réglages
   (404), elle reste en attente, puis est oubliée de même.

## Ce que voient les utilisateurs

| Client | Réglage général | Par conversation |
|---|---|---|
| iPhone et Mac | Réglages › Style de mes messages : « Afficher les styles des autres », désactivé par défaut | Infos de la conversation, zone Groupe (ou Conversation) : ligne « Styles des autres » (menu à trois choix) |
| Web | Réglages, sous l'éditeur de style : même case | Panneau « Infos », zone Groupe (ou Conversation) : même ligne (liste déroulante) |
| Android | Réglages › Style de mes messages : même interrupteur | Infos de la conversation, zone Groupe (ou Conversation) : même ligne (menu) |

## API (ajouts)

- `SettingsDto.conversations: [{"conversation_id": uuid, "show_others_styles": bool}]` : mes choix par
  conversation, seulement ceux des conversations dont je suis membre (absent d'un serveur plus ancien : liste vide).
- `PATCH /conversations/{id}/settings` `{"show_others_styles": bool|null}` → 200 SettingsDto. `true`/`false` :
  mon choix pour cette conversation ; `null` : le supprimer ; absent : rien ne change. Membre seulement
  (403 `not_member`). Un changement émet `settings.changed` (privé), comme `PATCH /settings`.
- `show_others_styles` vaut `false` par défaut.

Résolution (dans chaque app) : `conversations[id] ?? show_others_styles`.

Détail : `docs/superpowers/research/2026-09-30-server-api.md`, section « Settings (personal) ».
