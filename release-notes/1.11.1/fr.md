Cette version est dédiée à ma femme si ingénieuse. Nous allons nous marier — merci pour ta patience et ta présence. Toutes les prochaines versions, j’aimerais les mettre à jour avec toi.

# Version %VERSION% (Build %BUILD%)

## Nouveautés et améliorations

### Disposition de la barre des menus

- La barre des menus peut désormais accueillir plusieurs instances indépendantes, chacune avec son propre élément de statut ; des préréglages intégrés couvrent réseau, CPU, GPU, mémoire, disque, consommation et ventilateur, et restent modifiables après ajout.
- Une instance prend en charge deux lignes, en mélangeant sources de données, texte et icônes intégrées, avec police, taille, couleur et alignement réglés par ligne ; les valeurs changent sans tremblement.
- Exportez toutes les instances ou importez-les en lot ; chaque instance peut définir séparément l’action au clic et au survol, et être désactivée seule depuis le menu contextuel.

### Fréquence de collecte

- Une nouvelle page « Fréquence de collecte » gère au même endroit la cadence du panneau, de la barre des menus, du Dock et de l’historique en arrière-plan, avec un curseur par collecteur.
- Trois préréglages — Économie, Équilibré, Réactif — appliquent tout d’un coup ; le rafraîchissement de l’interface peut être limité séparément, et les collecteurs sans utilisateur se mettent en pause automatiquement.

### Actions rapides

- Les pastilles de maintien en éveil deviennent une grille d’actions rapides réorganisable, avec maintien du système en éveil, mode sombre, Night Shift, verrouillage de l’écran et économiseur d’écran.
- La grille peut afficher 4 ou 5 éléments par ligne ; avec « Empêcher la mise en veille lors de la fermeture du capot » et uniquement l’écran intégré, fermer le capot éteint l’écran, désactivable dans les réglages.

### Apparence

- Nouveau Réglages › Panneau d’état › Apparence : suivre le système, clair ou sombre. Cela n’affecte que les fenêtres de Status Trio et s’applique immédiatement.

### Configuration et réglages

- L’assistant de première configuration gagne une page pour cocher les sections du panneau d’état et les préréglages de la barre des menus.
- La barre latérale des réglages est désormais composée de trois groupes repliables, avec des pages réorganisées ; Panneau d’état et Réglages de l’app restent épinglés en bas ; de nouveaux styles d’unité de vitesse (standard/compact/minimal) s’appliquent au panneau et à la barre des menus.

### Fréquence du CPU

- La fréquence estimée couvre désormais M1–M6, corrige `0.00 GHz` sur M4/M5, et ajoute la détection multi-cluster et l’affichage des super-cœurs pour M5 Pro/Max et M6.

## Corrections

- Les niveaux de batterie Bluetooth s’affichent immédiatement depuis le cache à l’ouverture du panneau, ne clignotent plus à la réouverture et gardent un ordre stable lors des relectures et des bascules radio.
- Correction : l’écriture de l’audio spatial AirPods était ignorée.
- Une ligne d’écoute repliée n’occupe plus qu’une ligne, la hauteur du panneau ne saute plus.
- La liste des applications les plus gourmandes de la carte réseau suit la cadence configurée au lieu de 5 secondes fixes.
- Correction de la largeur des colonnes de cartes à 940 pt, du pied de page fixe des pages panneau et application, et de l’affichage des tuiles colorées.
- Les panneaux masqués libèrent leur contenu, le CPU au repos des instances de la barre des menus baisse, le rendu ne redessine qu’aux valeurs modifiées et l’écoute du volume est pilotée par événements.
