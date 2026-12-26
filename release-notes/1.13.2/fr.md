# Version %VERSION% (Build %BUILD%)

## Optimisations

### Barre des menus

- Le rendu des groupes de la barre des menus a été optimisé : les icônes, images de texte et images de l’animation de charge inchangées sont mises en cache pour éviter les redessins répétés. Cela réduit l’utilisation du processeur et la consommation d’énergie au repos, avec une amélioration plus marquée pendant la charge.

## Corrections

### Surveillance

- Le classement de la mémoire n’omet plus les processus appartenant à root ou à d’autres utilisateurs : lorsque l’empreinte physique ne peut pas être lue, il utilise désormais la mémoire résidente (RSS) toujours fournie par le système. Les processus comme les machines virtuelles Parallels ne disparaissent donc plus de la liste.
