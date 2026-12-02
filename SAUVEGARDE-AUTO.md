# Envoi automatique de la sauvegarde du soir (e-mail + WhatsApp)

Principe : chaque heure, une fonction Supabase regarde quelles boutiques ont activé la sauvegarde pour cette heure, puis envoie le fichier par e-mail (Resend) et par WhatsApp (API officielle de Meta). Le fichier se réimporte dans l'app (Paramètres > Importer un fichier).
L'heure choisie dans l'app est convertie en heure UTC (= heure d'Abidjan). Un historique de 30 jours est aussi gardé sur le serveur (table `shop_backups`).

## 1. Base de données
Supabase > SQL Editor : exécutez `backup-auto.sql` (après `supabase.sql`).

## 2. Stockage
Supabase > Storage > New bucket : nom `backups`, **privé**.

## 3. E-mail (Resend)
1. Créez un compte sur resend.com, puis une clé API.
2. Sans domaine vérifié, Resend n'envoie qu'à l'adresse de votre compte : vérifiez un domaine pour envoyer aux boutiques de vos clients, puis définissez `MAIL_FROM`.

## 4. WhatsApp (API Cloud de Meta)
1. developers.facebook.com > créez une app Business > ajoutez le produit WhatsApp. Notez le **Phone number ID** et créez un **jeton permanent**.
2. WhatsApp Manager > Modèles de message : créez `sauvegarde_du_soir`, langue français, catégorie Utilitaire, avec :
   - en-tête de type Document (exemple de fichier à fournir)
   - corps : « Sauvegarde du soir de {{1}} du {{2}}. Conservez ce fichier : il se réimporte dans l'application. »
3. Attendez l'approbation du modèle. En mode test, Meta n'autorise que quelques numéros vérifiés ; la vérification de votre entreprise est nécessaire pour écrire à de vrais clients. Les messages modèles sont payants (tarif Meta par conversation).

## 5. Déployer la fonction
Avec la CLI Supabase :
```
supabase functions deploy nightly-backup --no-verify-jwt
supabase secrets set CRON_SECRET=un-long-secret-au-hasard RESEND_API_KEY=... MAIL_FROM="Poissonnerie Pro <noreply@votre-domaine>" WA_TOKEN=... WA_PHONE_ID=... WA_TEMPLATE=sauvegarde_du_soir
```

## 6. Planifier
Dans `backup-auto.sql`, décommentez le bloc final, remplacez `REFERENCE_PROJET` et `VOTRE_CRON_SECRET`, puis exécutez-le seul.

## 7. Tester
Dans l'app, connectez la boutique, saisissez e-mail et WhatsApp, activez, choisissez l'heure UTC courante puis Enregistrer. Au prochain passage de l'heure pleine, le mail et le message arrivent. Les erreurs s'affichent dans Supabase > Edge Functions > nightly-backup > Logs.

## À savoir
- Le fichier contient les ventes et les données de la boutique : le fichier n'est pas chiffré. Renseignez uniquement l'e-mail et le numéro du propriétaire.
- Le lien WhatsApp du fichier expire après 7 jours.
- Un jour où l'envoi échoue, il est retenté à la même heure le lendemain seulement ; consultez les logs.
