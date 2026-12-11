# Version %VERSION% (Build %BUILD%)

## Nouvelles fonctionnalités et améliorations

### Panneau et barre des menus

- Choisissez l'animation d'ouverture du panneau d'état dans Réglages : Fondu (par défaut), Chute, Glissement, Rapide ou Aucune.
- La largeur d'une instance de la barre des menus est désormais un minimum réel : les valeurs plus longues élargissent l'élément au lieu d'être tronquées, et les débits réseau inférieurs à 1 Ko/s s'affichent en o/s.
- Les actions rapides peuvent afficher 2 à 5 tuiles par ligne, avec une hauteur de tuile distincte (Compacte, Standard, Large) ; une liste courte s'étend sur toute la ligne.
- Les actions rapides incluent une surcouche de nettoyage de l'écran qui couvre l'écran actuel et affiche son raccourci de sortie.
- Le classement de la mémoire affiche maintenant l'empreinte physique et le RSS côte à côte.
- La température de la batterie peut utiliser l'unité °C complète dans les anneaux de la barre des menus et du Dock (Réglages › Surveillance matérielle).
- Nouvelle option : la molette règle les curseurs de volume, de luminosité et d'entrée ; désactivée, elle fait défiler le panneau.
- La page de détail attachée conserve sa hauteur entre les ouvertures, apparaît en fondu avec le résumé, et le panneau reste défilable pendant que sa hauteur se stabilise.
- Les lignes des casques tiers ne conservent plus un espace vide de mode d'écoute lorsqu'une lecture se termine sans contrôle.
- La liste des instances de la barre des menus reste accessible dans une fenêtre étroite, et les unités de vitesse affichent désormais des exemples.

### Batterie et charge

- « Charger à 100 % maintenant » dispose de son propre interrupteur d'annulation, désactivé par défaut ; son activation demande une confirmation. L'annulation réécrit la limite de charge configurée dans Réglages.
- Le résumé du panneau et la page de détails de la batterie partagent désormais le même bouton de charge.
- Le mode haute performance suit désormais la clé d'écriture unifiée `powermode` lorsque `pmset -g` la signale (macOS 15.8 et firmware ultérieur).

### Limite de charge sur macOS 13–15 (bêta)

- Une nouvelle limite de charge expérimentale maintient un plafond de 80 à 100 % via l'assistant d'alimentation : `BCLM` sur Intel, `CH0B`/`CH0C`/`CHTE` sur Apple Silicon, ou la bande firmware `bfD0`/`bfE0`/`bfF0` sur macOS 15.7 et ultérieur.
- Choisissez si fermer le capot met la charge en pause ou garde le Mac éveillé jusqu'au plafond.
- « Charger à 100 % maintenant » s'arrête à 100 % et restaure le plafond.
- Après une mise à jour de macOS, la limite se désactive automatiquement ; réactivez-la si vous la souhaitez toujours.
- Il s'agit d'une bêta : le comportement sur matériel réel est encore en cours de validation. Désactivez la charge optimisée de macOS pour qu'elle n'entre pas en conflit avec la limite, et utilisez l'action de restauration dans Réglages si une écriture est interrompue.
