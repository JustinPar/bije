# Agents IA : limites d'écriture et marque « via l'IA de … »

Demande du 2026-10-17, suite du serveur MCP (`2026-10-14-mcp-agents-design.md`). Décisions de l'utilisateur ce
jour-là : limiter ce qu'un agent écrit au nom de quelqu'un (pas de « 30 messages dans chaque groupe ») ; montrer
qu'un message vient de l'IA de Martin, et non de Martin à la main. La suppression automatique des données lues
et envoyées est remise à plus tard.

## Limites d'écriture

### Avant

20 envois par agent sur 10 minutes, en mémoire. Trois failles : rien sur la répartition (20 messages dans un
groupe, ou un dans chacun de 20 groupes), deux agents doublent la limite, un redémarrage l'oublie.

### Règles

- **Par personne, tous ses agents confondus** : on ne contourne pas la limite en branchant un second agent.
- **Comptées en base** (`agent_actions` : personne, conversation, `message` ou `reaction`, date), donc valables
  après un redémarrage. La purge quotidienne efface les lignes de plus d'un jour.
- Limites (`server/src/mcp/limits.rs`) :
  - 3 messages par heure dans une même conversation ;
  - 5 conversations différentes par heure (écrire encore dans l'une des 5 reste possible) ;
  - 20 messages sur 24 heures ;
  - 30 réactions (ajoutées ou retirées) par heure.
- Un refus est un résultat `isError` qui nomme la limite et l'attente (en minutes, en heures au-delà de deux heures), et demande à l'agent de prévenir
  l'utilisateur plutôt que de réessayer en boucle. Les consignes du serveur et la description de `send_message`
  donnent les chiffres.
- Une nouvelle tentative d'un envoi déjà passé (même `idempotency_key`) ne coûte rien.
- Seul ce qui arrive dans la conversation compte : un envoi refusé (texte vide, réponse à un message d'une autre
  conversation…) ou une réaction refusée rend sa place, de même qu'un second appel simultané avec la même clé.
- Prise de place sérialisée par personne (verrou consultatif dans la transaction) : deux agents ne prennent jamais
  tous deux la dernière place.
- Les envois de la personne elle-même, depuis les apps, ne sont jamais limités.
- La limite de 120 requêtes par minute et par agent sur `/mcp` reste, en mémoire.

## Marque « via l'IA de … »

- Le message reste celui de Martin : sa bulle, son nom, ses couleurs. Dessous, à côté de l'heure :
  « ✨ via l'IA de Martin », et « ✨ via ton IA » sur mes propres messages.
- Notification, push comme locale (Mac, web, Android) : « Martin (via son IA) dans Famille », « Martin (via son IA) te mentionne… ».
- Sur un message supprimé, la marque disparaît, comme « modifié ».
- L'agent qui lit voit `via_agent: true` sur ces messages.
- Le `client_id` reste un UUID dérivé de l'agent, de la conversation et de la clé (idempotence) : la marque est
  le champ, pas l'identifiant.

## API (ajouts seulement)

- `MessageDto.via_agent` (bool). Un serveur plus ancien l'omet : lu comme `false`. Fixtures de messages mises à
  jour (`message.json`, `messages_page.json`, `sync_*.json`, `voice_*.json`, `file_message.json`,
  `gif_message.json`).
- Migration `0023_agent_messages.sql` : colonne `messages.via_agent` (défaut `false`) et table `agent_actions`.
  Un binaire plus ancien ignore les deux.
- Contrat : MessageDto et section 10 de `docs/superpowers/research/2026-09-30-server-api.md`.

## Clients

| | iPhone et Mac | web | Android |
|---|---|---|---|
| Décodage | `MessageDTO.viaAgent` (optionnel) | `Message.via_agent?` | `MessageDto.viaAgent` (défaut `false`) |
| Stockage | GRDB `v17-via-agent`, colonne `viaAgent`, resynchronisation | aucun changement (le message est gardé tel quel) | base locale version 13, colonne `viaAgent`, resynchronisation |
| Texte | `MessageText.viaAgentLabel` | `viaAgentLabel` (`lib/logic/text.ts`) | `MessageText.viaAgentLabel` |
| Affichage | pied de bulle (`MessageBubble.swift`) | ligne d'heure (`Bubble.svelte`) | pied de bulle (`MessageBubble.kt`) |

La resynchronisation des apps natives (comme pour les GIF) rend la marque aux messages d'agent déjà reçus.

## Hors périmètre

- Suppression automatique des données (messages d'agent au bout de N jours, messages éphémères par groupe,
  journaux) : à reprendre plus tard. Ce que l'agent a lu chez son fournisseur ne dépend que des réglages du compte
  de la personne chez ce fournisseur ; Bije ne garde aucune trace des lectures.
- Réglages des limites par groupe ou par personne.
