# Encoche

Une app gratuite qui transforme l'encoche de ton Mac en tableau de bord : musique, agenda, minuteur, notifications, agents IA (Claude Code, Cursor, Codex), limites d'utilisation Claude, terminal, étagère de fichiers, notes, presse-papiers, météo, performances…

Passe la souris sur l'encoche : le panneau s'ouvre. Clique sur une icône pour changer de module.

## Installer

1. Télécharge **Encoche.zip** dans la page [Releases](../../releases/latest) et décompresse-le.
2. Glisse **Encoche.app** dans ton dossier **Applications**.
3. Ouvre-la. macOS affiche « Apple n'a pas pu vérifier… » : clique sur **OK**.
4. Va dans **Réglages Système → Confidentialité et sécurité**, descends et clique sur **Ouvrir quand même** à côté d'Encoche, puis confirme.

L'app n'est pas signée par Apple (c'est un projet entre amis) : cette manipulation n'est à faire qu'une fois.

Encoche vit dans la barre des menus (icône en haut à droite) et n'apparaît pas dans le Dock.

**Configuration requise :** macOS 14 (Sonoma) ou plus récent, Mac Apple Silicon ou Intel. Fonctionne aussi sans encoche (le panneau sort du haut de l'écran).

## Premiers réglages

Ouvre le panneau puis l'icône de réglages (curseurs, en haut à droite).

- **Limites Claude** : clique sur *Se connecter à Claude* et connecte-toi à claude.ai. Encoche affiche alors tes vraies limites (session de 5 h, semaine).
- **Agents IA** : clique sur *Installer les connexions* pour relier Encoche à Claude Code, Cursor et Codex (demandes d'autorisation dans l'encoche, agents en cours, fin de tâche). Nécessite `python3` (macOS le propose à l'installation au premier besoin). Tes fichiers de réglages sont sauvegardés avant, en `*.bak-encoche`, et le bouton *Retirer* défait tout.
- **Modules** : choisis ceux qui s'affichent et leur ordre.

macOS demandera certaines autorisations au fil de l'usage (Spotify/Musique, Calendrier, Rappels, caméra pour le miroir…) : accepte celles des modules que tu utilises.

## Compiler soi-même

Il faut les outils de ligne de commande Xcode (`xcode-select --install`).

```bash
./build.sh
```

L'app est produite dans `build/Encoche.app` et l'archive à partager dans `dist/Encoche.zip`.

## Vie privée

Tout reste sur ton Mac. Encoche ne contacte que les services que tu utilises : claude.ai (tes limites, avec ta propre session), cursor.com (ton forfait Cursor, si tu es connecté dans Cursor), la météo (Open-Meteo) et GitHub via `gh` si tu l'as installé. Aucune donnée n'est envoyée ailleurs.

## Crédits

Terminal intégré : [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT). Logos des services : [Simple Icons](https://simpleicons.org) (CC0).
