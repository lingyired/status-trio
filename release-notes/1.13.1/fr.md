🎄 Joyeux Noël à tous !

# Version %VERSION% (Build %BUILD%)

## Nouvelles fonctionnalités et améliorations

### Groupes de la barre des menus

- Nouveaux groupes de la barre des menus : réunissez icônes et texte dans un même groupe et réglez librement l’espace à l’intérieur — idéal pour une barre des menus plus compacte.
- Plusieurs groupes sont pris en charge, et n’importe quelle icône et texte peuvent être associés librement.

### Position d’affichage

- L’ancienne position d’affichage à quatre choix devient trois interrupteurs indépendants : « Afficher l’icône dans le Dock », « Afficher les icônes dans la barre des menus » (icône principale et instances d’icône incluses) et « Afficher les instances de texte dans la barre des menus ». L’entrée des réglages s’appelle désormais « Position d’affichage et Dock ».

### Texte et icônes de la barre des menus

- La page « Disposition de la barre des menus » devient « Disposition du texte de la barre des menus ». Les instances de texte sont désormais dessinées directement dans une vue : le texte s’aligne sur les pixels de l’appareil, paraît plus net et suit immédiatement l’apparence claire/sombre du système.
- Les instances de texte disposent d’un réglage « Interligne » (0–8 pt), enregistré avec chaque instance.
- L’anneau extérieur scindé des AirPods est aligné sur l’anneau de batterie fermé : largeur de l’ouverture supérieure et position verticale corrigées pour les anneaux carrés (#457).

### Actions rapides

- « Nettoyer le clavier » bloque désormais aussi les touches de fonction F1–F12 ; alimentation, veille, redémarrage et extinction restent disponibles.
- Nouvelle option « Bloquer aussi le trackpad et la souris » (désactivée par défaut) : clics, glissements et défilements sont ignorés pendant le nettoyage pour éviter les contacts accidentels.
- La sortie se fait maintenant en maintenant Esc pendant 3 secondes (relâcher ou appuyer sur une autre touche annule) au lieu de ⌃⌥⇧⌘+Return ; l’indication de sortie reste visible pendant le nettoyage.

### Réglages

- « Lancer à l’ouverture de session » reste désormais synchronisé avec le système : les éléments déjà inscrits ou supprimés sont considérés comme réglés, l’état est relu à l’activation de l’app, et une revérification automatique suit un bref délai après le basculement (#450).

## Corrections

### Panneau et barre des menus

- À la première ouverture, le panneau n’affiche plus le résumé collé en haut avec une grande zone vide en dessous ; après le réveil du système ou un écran externe allumé tardivement, la barre des menus et le panneau refont la vérification post-réveil (#459).
- Les anneaux CPU/GPU/mémoire/SSD du panneau affichent `--` avant le premier relevé au lieu d’un faux 0 % ; une mesure manquante déclenche un relevé supplémentaire 0,4 s plus tard, pour que l’ouverture n’attende plus le cycle suivant.
- Correction du chevron de dépliage Wi-Fi qui n’était pas cliquable.
- La coche de sélection des détails Wi-Fi se met à jour immédiatement après un changement de réseau (#460).
- Correction de la ligne de version du menu contextuel qui pouvait être repliée sur macOS 26 et plus récent.
- Position des indicateurs supérieurs optimisée lorsque l’icône de la barre des menus mesure moins de 26 pt.

### Surveillance

- Le prélèvement des principales apps utilisant le GPU est rétabli : plus de limitation par architecture CPU, prise en charge des versions de macOS qui exposent le temps GPU cumulé directement sur le nœud client, et plafond de l’intervalle de mesure porté à 60 secondes.
