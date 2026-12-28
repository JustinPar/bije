# L'IA de Bije

Un petit processus Node qui parle aux fournisseurs d'IA avec l'[AI SDK de Vercel](https://ai-sdk.dev), seule voie de
toutes les demandes d'IA du serveur (`@ia`, résumés, traductions, mémoire, Bijoux, recherche, vocaux). Le SDK n'existe
qu'en TypeScript et le serveur est en Rust : le serveur lance ce processus, le surveille et le relance
(`server/src/ai/bridge.rs`). Il n'y a rien à lancer à la main. Spec :
`docs/superpowers/specs/2026-12-28-ai-providers-design.md`.

- **Échange** : une ligne JSON par message, sur l'entrée et la sortie standard (`src/protocol.ts`). Aucun port ouvert ;
  la clé du fournisseur n'est ni dans les arguments ni dans l'environnement.
- **Fournisseurs** (`src/providers.ts`) : Anthropic, OpenAI, Google, Mistral, OpenRouter, Vercel AI Gateway, Ollama,
  serveurs compatibles OpenAI. Web et exécution de code : les outils du fournisseur ; Ollama et les serveurs compatibles
  lisent seulement les pages dont le lien est dans la conversation, jamais une adresse privée.
- **Erreurs** (`src/errors.ts`) : crédit épuisé, clé refusée, surcharge… ramenées à une courte liste.
- **Repli** (`src/generate.ts`) : trois essais au plus après une panne passagère ; un modèle qui refuse les outils ou le
  JSON imposé reçoit une demande plus simple.

## Commandes

Node 22.13 ou plus.

```bash
npm ci
npm test           # de faux fournisseurs sur 127.0.0.1 : ni clé ni réseau
npm run check      # types
npm run build      # dist/bridge.mjs, un seul fichier ; dist/LICENSES.txt
```

En local, le serveur trouve ce fichier avec `AI_DIR=../ai/dist` (`server/.env.example`). Dans une release ou l'image
Docker, il est dans `ai/`, à côté du binaire.
