# Version %VERSION% (Build %BUILD%)

## Nouveautés et améliorations

### Icônes et anneaux

- Le pourcentage de pression mémoire est désormais disponible et peut servir de source de données pour le repère supérieur, l’arc supérieur, l’indicateur inférieur et « Surveillance système → Affichage dans l’anneau ».
- Les anneaux AirPods peuvent utiliser des couleurs distinctes pour l’écouteur gauche, l’écouteur droit et la disposition à arc unique ; la page AirPods affiche maintenant des conseils sur l’autorisation Bluetooth et « Afficher la batterie des appareils Bluetooth ».
- « En charge » et « Connecté (ne charge pas) » ont désormais des couleurs distinctes et réglables séparément ; les configurations existantes conservent automatiquement leur ancienne couleur de charge.

### Surveillance système et panneau d’état

- Les intervalles de rafraîchissement de la surveillance matérielle peuvent être réglés par mesure : utilisation CPU, utilisation GPU, mémoire, réseau, température et E/S disque. La liste des apps à forte utilisation a son propre intervalle. Le panneau lit les dernières valeurs au rythme défini, tandis que les icônes restent en temps réel ; l’ancien intervalle unique est migré automatiquement.
- La liste de consommation d’énergie des apps de la page Batterie a été améliorée : elle estime désormais l’énergie à partir du CPU et du GPU, ce qui rend le calcul plus précis, et la fenêtre de statistiques couvre la dernière minute.
- Le classement conserve les 10 premières apps, en affiche 5 par défaut et peut être déplié/replié avec l’état mémorisé ; lorsque la surveillance en arrière-plan est activée, l’intervalle d’échantillonnage peut descendre à 5 secondes (la page continue de s’actualiser toutes les 5 secondes lorsqu’elle est ouverte).
- Les lignes de batterie des appareils Bluetooth affichent maintenant un éclair de charge à côté du pourcentage (séparément pour les AirPods gauche, droit et le boîtier).
- Le schéma de flux d’énergie affiche désormais l’appoint de la batterie au prorata des watts lorsque l’adaptateur ne fournit pas assez de puissance et que la batterie se décharge en même temps ; le libellé « Puissance système » du panneau d’état devient « Puissance totale de la machine ».

## Corrections

- La vérification automatique des mises à jour n’affiche plus de fenêtre et ne vole plus le focus lorsqu’une autre app est en plein écran (par exemple un jeu) ; elle est reportée et relancée une fois après la sortie du plein écran. Les vérifications manuelles ne sont pas affectées.
- Correction de la première ligne (numéro de version) coupée et de la flèche de défilement dans le menu contextuel de la barre des menus sous macOS 15 ; le menu est désormais ancré sous l’élément de statut.
- Correction du mode Haute puissance limité à tort à macOS 26.4 ; il est désormais conditionné par Apple Silicon et la capacité `pmset`, avec la commande appropriée sous macOS 26 et les versions antérieures.
- Lorsque le système est en sourdine, le chiffre du volume et l’arc en haut de l’anneau matériel affichent maintenant 0 au lieu du pourcentage d’avant la sourdine.
- Correction de la batterie AirPods qui revenait à la batterie du Mac ou restait sur un espace réservé après environ 60 secondes lorsque AirPods était choisi comme source de l’arc supérieur.
- Correction du défilement horizontal du trackpad dans le panneau influencé par « Défilement naturel » ; il est désormais fixé : vers la droite augmente, vers la gauche diminue.
- Correction de l’IP locale Wi-Fi masquée lorsque l’autorisation de localisation n’est pas accordée ; elle reste maintenant affichée (Connecté · IP), seul le nom du Wi-Fi nécessite l’autorisation.
- Correction des pages de détails matériels qui s’ouvraient vides et des données disque/mémoire qui attendaient le rafraîchissement suivant ; un cache des 5 dernières minutes est maintenant restauré et les données disque/mémoire s’affichent immédiatement.
- Correction du sélecteur de couleur des anneaux AirPods qui n’affichait pas la couleur actuellement appliquée.
- Correction d’une fausse erreur DS-R4 sur les Mac où « Maintenir éveillé couvercle fermé » n’a jamais été activé ; le commutateur affiche désormais le bon état initial et fonctionne au premier clic.
