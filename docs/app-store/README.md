# Dossier App Store

Tout ce qu'il faut pour soumettre Bije (iPhone et Mac, une seule fiche `com.riento.bije`) à l'App Store.
L'app est déjà sur TestFlight : le build, la signature, les notifications et le chiffrement sont réglés.

## 1. Décision : liste publique ou distribution non répertoriée

Bije est sur invitation et ne sert qu'à un cercle de proches. Deux possibilités :

- **Distribution non répertoriée (recommandée)** : l'app est invisible dans les recherches de l'App Store. On ne
  l'installe que par son lien. C'est le canal prévu par Apple pour une app destinée à un public restreint.
  - La relecture d'Apple est la même : les blocages du point 2 restent à lever.
  - La demande se fait par le formulaire Apple « Unlisted App Distribution »
    (`https://developer.apple.com/support/unlisted/request/`), puis la fiche passe en « non répertoriée ».
- **Liste publique** : n'importe qui trouve l'app, mais personne ne peut s'inscrire sans invitation. Apple refuse
  souvent une app qui n'est pas utilisable par le grand public (règle 4.2 / 3.2).

## 2. Blocages avant la soumission

| Règle Apple | Ce qui manque | Suivi |
|---|---|---|
| 5.1.1(v) : une app où l'on crée un compte doit permettre de le supprimer depuis l'app | Supprimer son compte (serveur et tous les clients) | #86 |
| 1.2 : contenu créé par les utilisateurs | Signaler un message, bloquer une personne, conditions d'utilisation acceptées à l'inscription | #3 (fait : spec `docs/superpowers/specs/2026-12-26-report-block-design.md`) |
| 5.1.1(i) : politique de confidentialité accessible dans l'app | Liens « Confidentialité » et « Assistance » dans Réglages | #88 |
| Fiche App Store | URL de confidentialité et d'assistance | site vitrine `site/` (Cloudflare Pages, `https://chat.bije.dev`, #5) : `site/confidentialite.html` et `site/support.html` ; chaque serveur sert les siennes (`server/legal/`) |

La fiche ne renvoie qu'au site vitrine, jamais à un serveur. Le site est publié par Cloudflare Pages à chaque passage sur `main` :

- `https://chat.bije.dev/confidentialite.html`
- `https://chat.bije.dev/support.html`

## 3. Fiche App Store Connect

Textes prêts à coller : [`fiche.md`](fiche.md).

| Champ | Valeur |
|---|---|
| Nom | Bije (si le nom est pris : « Bije Messagerie ») |
| Langue principale | Français |
| Catégorie | Réseaux sociaux (déjà déclarée dans `Info.plist`) |
| Prix | Gratuit |
| URL de confidentialité | `https://chat.bije.dev/confidentialite.html` |
| URL d'assistance | `https://chat.bije.dev/support.html` |
| Copyright | `2026 Justin Pariente` |
| Version | `1.0.0` (`MARKETING_VERSION` dans `ios/project.yml`, décidé le 2026-12-28) |
| Chiffrement | déjà déclaré exempté (`ITSAppUsesNonExemptEncryption = false`, HTTPS seulement) |
| Connexion avec Apple | pas obligatoire : aucune connexion par un service tiers |

## 4. Confidentialité de l'app (« App Privacy »)

Réponse générale : l'app collecte des données, **aucune n'est utilisée pour le pistage**.

| Catégorie Apple | Donnée | Usage | Liée à l'identité |
|---|---|---|---|
| Coordonnées → Nom | nom affiché | Fonctionnement de l'app | oui |
| Contenu utilisateur → E-mails ou messages | messages, réactions, réponses | Fonctionnement de l'app | oui |
| Contenu utilisateur → Photos ou vidéos | photos et vidéos envoyées, photo de profil | Fonctionnement de l'app | oui |
| Contenu utilisateur → Données audio | messages vocaux | Fonctionnement de l'app | oui |
| Contenu utilisateur → Autre contenu utilisateur | fichiers, sondages, réactions | Fonctionnement de l'app | oui |
| Identifiants → Identifiant de l'appareil | jeton de notification (APNs) | Fonctionnement de l'app | oui |
| Identifiants → Identifiant utilisateur | identifiant du compte | Fonctionnement de l'app | oui |

Rien d'autre :
- pas de localisation, de contacts ni de données de santé ;
- pas d'outil d'analyse d'audience ni de rapport de plantage tiers ;
- pas de publicité.

## 5. Classification par âge

Questionnaire d'App Store Connect :

- tous les contenus sensibles (violence, sexualité, jeux d'argent, etc.) : **Aucun** ;
- messagerie et chat entre utilisateurs, contenu créé par les utilisateurs : **Oui** ;
- navigateur web sans restriction : **Non**.

Apple calcule l'âge minimum. La politique de confidentialité exclut les moins de 13 ans.

## 6. Captures d'écran

- **iPhone** (obligatoire) : 3 à 10 captures en 6,9 pouces (1320 × 2868, iPhone 17 Pro Max). App Store
  Connect réduit lui-même les captures pour les autres tailles. Pas d'iPad : l'app est iPhone seulement
  (`TARGETED_DEVICE_FAMILY = 1`).
- **Mac** (si l'app Mac est soumise en même temps) : 1 à 10 captures en 16:10, par exemple 2880 × 1800.
- Suite proposée :
  1. liste des conversations ;
  2. un groupe avec photos et réactions ;
  3. `@ia` qui répond ;
  4. le résumé des non-lus ;
  5. le style des bulles.
- Ne montrer que des données de démonstration (fixtures des tests UI, `ios/Bije/App/UITestHooks.swift`), aucune
  vraie conversation.

## 7. Compte de démonstration pour Apple

Apple doit pouvoir se connecter sans invitation, sur un serveur de démonstration (spec
`docs/superpowers/specs/2026-12-26-app-store-prep-design.md`, section 4), jamais sur l'instance de référence. Avant la
soumission :

1. Sur le serveur de démonstration (ses propres `OPERATOR_NAME` et `OPERATOR_CONTACT` réglés), lancer
   `server demo-seed` (mode d'emploi : `deploy/README.md`, section Serveur de démonstration). La commande crée les
   comptes fictifs « Apple Review », « Camille » et « Hugo » (conditions acceptées), le groupe « Les copains » avec
   l'IA, une conversation à deux, des messages, des réactions et un sondage, et laisse des non-lus à « Apple Review »
   pour le résumé. Elle affiche le mot de passe généré de chaque compte : le noter tout de suite (relancée, elle ne
   les affiche plus ; `server demo-seed --reset-passwords` en génère de nouveaux).
2. Avec le compte de l'exploitant (pas un compte de démonstration), créer le groupe de modération et le choisir :
   `server moderation-group <groupe>`. `demo-seed` n'y touche pas.
3. Si l'IA de ce serveur est branchée, vérifier que `@ia` répond, et qu'elle reste disponible pendant toute la
   relecture. Sinon, l'IA répond « L'IA est hors ligne pour le moment » : le dire dans les notes de relecture.
   Jamais de fournisseur d'IA externe sur ce serveur (`AI_PROVIDER` vide, `none` ou `ollama`) : les notes de
   relecture l'affirment (`fiche.md`, décision du 2026-12-28).
4. Coller dans les notes de relecture (`fiche.md`) l'adresse du serveur de démonstration, le nom « Apple Review » et
   son mot de passe, sans les commiter (le dépôt est public).
5. Après l'acceptation, garder le serveur et le compte : Apple les réutilise à chaque mise à jour.

## 8. Étapes, dans l'ordre

1. Site vitrine : dans Cloudflare › Workers & Pages › Create › Pages › « Connect to Git » › `JustinPar/bije`,
   branche de production `main`, sans commande de build, dossier de sortie `site`. Puis « Custom domains » › `chat.bije.dev`.
   Vérifier les deux URL du point 2.
2. Lever les blocages du point 2. Les livrer jusqu'à `main` : la fonctionnalité doit être dans le build soumis.
3. Monter le serveur de démonstration (Railway, PR #1) : régler `OPERATOR_NAME` et `OPERATOR_CONTACT`, lancer
   `server demo-seed` (point 7), vérifier ses pages `/confidentialite.html`, `/support.html` et `/conditions.html`.
   Y choisir le groupe de modération (`server moderation-group <groupe>`, un groupe où
   seul l'exploitant est membre) : c'est là qu'arrivent les signalements, à traiter sous 24 h.
4. Passer `MARKETING_VERSION` à `1.0.0` et laisser Xcode Cloud produire le build.
5. Préparer le compte de démonstration (point 7).
6. Faire les captures (point 6).
7. Dans App Store Connect, sous l'app Bije, créer la version 1.0 (iOS, et macOS si voulu), puis :
   - coller la fiche ;
   - remplir la confidentialité (point 4) et l'âge (point 5) ;
   - choisir le build ;
   - remplir les notes de relecture.
8. Pour la distribution non répertoriée : envoyer le formulaire Apple et choisir « Publication manuelle ». Apple
   peut demander la distribution non répertoriée au moment de la relecture.
9. Soumettre.
