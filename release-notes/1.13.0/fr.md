# Version %VERSION% (Build %BUILD%)

## Nouvelles fonctionnalités et améliorations

### Plusieurs instances d’icône

- Ajoutez plusieurs instances d’icône : chaque icône peut définir ses propres anneaux, son icône centrale, son affichage inférieur et son action au clic.
- Nouvelles formes d’anneau « carré à angles droits » et « carré arrondi ».

### Barre des menus et apparence des icônes

- La fréquence CPU est disponible dans l’icône centrale : elle affiche la fréquence de la puce pondérée par le nombre de cœurs P/E/S ; si la lecture manque ou est périmée, la dernière estimation reste affichée au lieu de faire clignoter `--`.
- L’icône centrale de la source d’entrée peut afficher la casse en anglais : suivre Verr. Maj / Maj, toujours A ou toujours a ; réglable par icône, les anciennes instances héritent de l’icône principale.
- Dans la barre des menus, l’élément « Batterie » avec la couleur « Suivre la source de données » réutilise la couleur d’état de l’anneau de batterie.
- À la première installation et au premier lancement, l’icône principale s’affiche par défaut à droite de la barre des menus (à environ 200 pt du bord droit).

### Instances de la barre des menus

- Chaque élément de la barre des menus peut remplacer la taille de police, le gras et les chiffres à chasse fixe ; sans valeur définie, il suit le style de la ligne actuelle.
- Les actions de détail permettent de choisir « Détail seulement » ou « Résumé + détail » côte à côte, enregistré par instance.

### Actions rapides

- Nouveau « Nettoyage du clavier » : bloque la saisie clavier normale, la souris et le trackpad continuent de fonctionner ; appuyez sur ⌃⌥⇧⌘+Return pour quitter. Nécessite l’autorisation Accessibilité.

### Réglages et recherche

- Nouvelle page « Couleurs » pour gérer toutes les couleurs d’icônes et de panneau au même endroit ; « Principale » suit l’apparence du système et les couleurs fixes conservent leur transparence.
- Recherche dans la barre latérale des réglages : tapez un mot-clé pour voir les résultats et cliquez pour accéder au réglage ; les recherches à plusieurs mots et par nom de métrique fonctionnent aussi.
- La fenêtre des réglages a désormais une largeur minimale de 1000 pt et peut être réduite jusqu’à 900 pt.
- « Réglages de l’app → Fenêtre → Rétablir la taille de la fenêtre des réglages » est disponible dans les versions release et trouvable par la recherche.
- Amélioration des traductions en chinois traditionnel.

### Panneau

- Les zones cliquables partagent désormais un même surlignage au survol ; les panneaux en verre utilisent le Liquid Glass natif.
- Correction de la mesure de hauteur des lignes AirPods, ainsi que du placeholder et de la détection du mode d’écoute Bluetooth.
- En apparence « Automatique », le passage en mode sombre ne désactive plus la planification automatique du système ; « Conserver Automatique » est désactivé par défaut et suit les changements de thème externes.

### Matériel et mémoire

- « Mémoire utilisée » correspond désormais à Moniteur d’activité ; nouvelle option « Inclure la mémoire purgeable dans la mémoire utilisée » (désactivée par défaut).
- La pression mémoire est désormais échantillonnée pour l’anneau RAM et la page mémoire, en conservant la dernière valeur lors de lectures lentes.
- Les seuils par défaut de la température CPU passent à : avertissement 75 °C, critique 90 °C.
- Les cartes d’anneau matériel suivent l’unité d’affichage choisie ; les écrans DDC externes indisponibles ne sont plus interrogés en boucle, et chaque écran peut réessayer la luminosité séparément.

### Veille et réveil

- La protection contre la veille avec capot fermé se relit et se restaure après une réinitialisation externe, et les écritures d’état sont confirmées par une relecture indépendante.
- Correction : la batterie ou la barre des menus ne se rafraîchissait plus après une nuit capot fermé.

### Performances

- Moins de surcoût lié à l’échantillonnage du disque, à la reconstruction de la barre des menus et aux écritures de réglages ; l’échantillonnage matériel reprend après le réveil de l’écran.
- Limitation du parallélisme des lectures de batterie après expiration du délai, pour qu’une ancienne valeur n’écrase pas la valeur actuelle.
