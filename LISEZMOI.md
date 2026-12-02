# Poissonnerie Pro : SaaS + app installable

## Contenu
- `index.html` : l'application (caisse, stock, fournisseurs)
- `admin.html` : VOTRE tableau de bord de gestion des abonnements
- `supabase.sql` : le backend (boutiques, synchro, licences, espace concepteur)
- `manifest.webmanifest`, `sw.js`, `icon-*.png` : installation sur téléphone + mode hors ligne

## Étape 1 : Backend Supabase (gratuit)
1. Créez un projet sur supabase.com
2. Ouvrez `supabase.sql`, remplacez `CHANGEZ_MOI` par VOTRE code maître (une seule fois, ne le partagez jamais)
3. SQL Editor > collez tout > Run
4. Project Settings > API : notez l'URL du projet et la clé `anon public`

## Étape 2 : Renseigner l'URL et la clé
Dans `index.html` ET `admin.html`, cherchez `var SAAS = { url: "", key: "" };` et collez votre URL et votre clé anon.
Vos clients n'auront plus qu'à saisir un code boutique et un mot de passe.

## Étape 3 : Hébergement HTTPS
Déposez le dossier sur Netlify Drop, Cloudflare Pages ou Vercel.
- App clients : https://votre-site/
- Votre tableau de bord : https://votre-site/admin.html (à ne pas communiquer)

## Étape 4 : Installer sur le téléphone
- Android (Chrome) : menu ⋮ > « Installer l'application »
- iPhone (Safari) : Partager > « Sur l'écran d'accueil »
- Vrai fichier .apk : pwabuilder.com avec votre adresse > Package for stores > Android

## Gérer vos abonnés (admin.html)
Code maître requis. Vous y voyez : nombre d'abonnés actifs, en essai, expirés, expirant sous 7 jours ; la liste des boutiques avec date de fin, appareils et dernière synchro ; et pour chacune : +30 j, +90 j, +1 an, illimitée, autre durée, suspendre, supprimer. Export CSV inclus.
Le renouvellement s'ajoute aux jours restants. Une boutique expirée est bloquée à sa prochaine connexion.

## Fonctionnement des licences
- Une nouvelle boutique reçoit 3 jours d'essai (modifiable : `update public.admin_config set trial_days = 0;` pour activer vous-même chaque boutique).
- La licence est décidée par le serveur ; le code maître n'est plus dans l'application.
- Trop d'essais de code maître : verrouillage de 15 minutes. Mots de passe de boutique : verrouillage de 10 minutes après 10 échecs.

## Sauvegarde du soir
Paramètres > Sauvegarde du soir : e-mail, numéro WhatsApp (format international sans +), heure, Activer.
- À l'heure choisie (ou à la prochaine ouverture si l'app était fermée), une copie est gardée sur l'appareil (14 jours) et un bandeau « Envoyer » apparaît.
- Sur téléphone, « Envoyer » ouvre le partage avec le fichier joint : choisissez Gmail ou WhatsApp (le destinataire se choisit dans cette fenêtre). Sur ordinateur : le fichier est téléchargé et l'e-mail / WhatsApp s'ouvrent préremplis, il reste à joindre le fichier.
- Restaurer : « Restaurer une copie » (copies locales) ou « Importer un fichier » (le fichier reçu par e-mail / WhatsApp).
- Un navigateur ne peut pas envoyer d'e-mail ou de message WhatsApp en arrière-plan : l'envoi réellement automatique demande un service serveur (non inclus).

## Limites connues
- La démo locale de 3 jours (avant connexion à une boutique) peut être contournée en vidant les données du navigateur ; seule la licence serveur est fiable.
- N'importe qui peut créer une boutique d'essai : mettez `trial_days = 0` si vous voulez contrôler les inscriptions.
- Le code PIN d'ouverture de certaines sections utilise encore un hachage léger.
- Les paiements ne sont pas gérés par l'app : vous encaissez vous-même (Mobile Money, etc.) puis ajoutez les jours.
