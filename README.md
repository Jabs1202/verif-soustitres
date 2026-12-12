# 🎬 verif-soustitres

Script Bash qui vérifie que les sous-titres d'une bibliothèque vidéo (Jellyfin, Plex, NAS…) sont **réellement présents et lisibles**.

Il ne se contente pas de lire les métadonnées : il **décode chaque piste de sous-titres** avec ffmpeg, comme le ferait un lecteur, puis donne un verdict par fichier avec sa justification.

## 🔍 Ce que le script détecte

- Pistes de sous-titres déclarées mais vides ou corrompues
- Sous-titres qui s'arrêtent avant la fin du film
- Pistes « forcées » uniquement (seuls les passages en langue étrangère sont traduits)
- Absence de sous-titres dans la langue principale (français par défaut)
- Texte avec un encodage cassé (`Ã©` à la place de `é`)
- Films en langue étrangère sans aucun sous-titre
- Numérotation d'épisodes mal formée (`E010`, `E1`, `EP1`)

Les films dont l'audio est uniquement en français ne sont pas signalés : ils n'ont pas besoin de sous-titres.

Formats pris en charge : `.mkv`, `.mp4`, `.m4v`, `.avi`, `.mov`, sous-titres texte (SRT, ASS, WebVTT, mov_text) et image (PGS des Blu-ray, VobSub des DVD), ainsi que les fichiers externes (`Film.fr.srt`…).

## 📋 Prérequis

Le script fonctionne sur Linux (toutes distributions, NAS comme ZimaOS, Synology, Unraid…) et macOS.

Logiciels nécessaires :

| Logiciel | Rôle |
|---|---|
| `bash` | Exécute le script (Bash 3.2 ou plus) |
| `ffmpeg` / `ffprobe` | Lecture et décodage des pistes (`ffprobe` est fourni avec `ffmpeg`) |
| `git` | Télécharger le script depuis GitHub |

Les autres outils utilisés (`awk`, `grep`, `sed`, `find`, `sort`…) sont présents d'origine sur Linux et macOS.

### Debian / Ubuntu

```bash
sudo apt update
sudo apt install bash git ffmpeg
```

### Fedora

```bash
sudo dnf install bash git ffmpeg
```

Sur Fedora, `ffmpeg` complet nécessite d'activer le dépôt RPM Fusion :

```bash
sudo dnf install https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm
sudo dnf install ffmpeg --allowerasing
```

### Arch / Manjaro

```bash
sudo pacman -S --needed bash git ffmpeg
```

### macOS

Installer Homebrew (une seule fois), puis les logiciels :

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
brew install git ffmpeg
```

### NAS (ZimaOS, Synology, Unraid…)

`bash` et `git` sont généralement déjà présents. Vérifier si `ffmpeg` l'est aussi :

```bash
ffmpeg -version
ffprobe -version
```

S'il manque, l'installer depuis le centre d'applications ou de paquets du NAS.

### Vérification

```bash
bash --version
git --version
ffmpeg -version
ffprobe -version
```

Le script vérifie aussi au démarrage que `ffmpeg` et `ffprobe` sont bien installés.

## 📥 Installation

```bash
git clone https://github.com/Jabs1202/verif-soustitres.git
cd verif-soustitres
```

## 🚀 Utilisation

```bash
sudo bash verif_soustitres_rapport.sh .
```

`sudo` est nécessaire si le dossier du script n'est pas accessible en écriture pour votre utilisateur (cas fréquent sur un NAS). Sinon, `bash verif_soustitres_rapport.sh …` suffit.

Le script peut être lancé depuis n'importe quel dossier : le rapport est toujours créé à côté du script.

Le script parcourt le dossier et tous ses sous-dossiers. On peut aussi lui donner un ou plusieurs fichiers :

```bash
sudo bash verif_soustitres_rapport.sh "Film 1.mkv" "Film 2.mkv"
```

Pour une grosse bibliothèque, le lancer en arrière-plan (il continue même si le terminal est fermé) :

```bash
sudo nohup bash /chemin/du/script/verif_soustitres_rapport.sh /chemin/vers/films > /dev/null 2>&1 &
tail -f /chemin/du/script/rapport_soustitres.txt
```

## 📄 Résultat

Pendant l'analyse, une barre de progression se met à jour chaque seconde avec l'étape en cours et le temps passé sur le fichier :

```
[#######--------]  47% 315/670 reste ~00:24:10 | 🔎 décodage 00:00:12 | Avatar.mkv
```

Chaque résultat s'affiche dès que son fichier est terminé. Le rapport `rapport_soustitres.txt` est enregistré :

- **dans le dossier du script**, même si le script est lancé depuis un autre dossier ou via un lien ;
- si ce dossier n'est pas accessible en écriture : dans le dossier personnel, sinon dans `/tmp`, avec un message conseillant de relancer le script avec `sudo` ;
- **une copie de secours** est toujours faite dans `/tmp/rapport_soustitres.txt` (lisible par tous, même si le script a été lancé avec `sudo`). Elle est effacée au redémarrage de la machine.

Les chemins exacts sont affichés à la fin :

```
📄 Rapport enregistré : /DATA/raid/Jellyfin/rapport_soustitres.txt
💾 Copie de secours : /tmp/rapport_soustitres.txt
```

Exemple de rapport :

```
🎬 Vérification des sous-titres — 12/12/2026 23:38

❌ [PROBLÈME]  Drive.mkv
    🔴 aucun sous-titre, ni intégré ni externe, alors que l'audio n'est pas en français (audio : eng)
❌ [PROBLÈME]  Ballerina.mkv
    🔴 aucune piste complète : seulement des pistes forcées (fre), les dialogues ne sont pas sous-titrés
🟠 [INCOMPLET] Game Of Thrones S07E01.mkv — sous-titres : eng fre(forcée:12)
    ⚠️  pas de sous-titres français complets (seulement une piste forcée)
✅ [OK]        Avatar.mkv — sous-titres : eng fre
✅ [OK]        Les Tontons Flingueurs.mkv — sous-titres : aucun
    💡 audio uniquement en français : pas de sous-titres nécessaires

==================== 📊 RÉSUMÉ ====================
Bilan : ✅ 224 OK, 🟠 12 incomplet(s), ❌ 36 avec problème(s), 💡 30 avec remarque(s) — ⏱️  durée 00:47:10

❌ À corriger en priorité (PROBLÈME) :
  - Drive.mkv
  - Ballerina.mkv

🟠 Il manque les sous-titres français (INCOMPLET) :
  - Game Of Thrones S07E01.mkv
```

| Symbole | Signification |
|---|---|
| ✅ `OK` | Sous-titres complets dans la langue principale, ou audio déjà en français |
| 🟠 `INCOMPLET` | Sous-titres utilisables, mais pas dans la langue principale |
| ❌ `PROBLÈME` | Aucun sous-titre complet, piste vide, corrompue ou coupée, encodage cassé |
| 🔴 | Détail d'un problème |
| ⚠️ | Détail de ce qui manque (fichier incomplet) |
| 💡 | Remarque sans gravité (langue secondaire absente, nommage…) |
| ❓ `INTROUVABLE` | Fichier ou dossier donné en argument qui n'existe pas |

## ⚙️ Configuration

En haut du script, sections `# Seuils` et `# Langues attendues` :

```bash
SEUIL_COUVERTURE=85
SEUIL_FORCEE=50

LANGUE_PRINCIPALE="fre"
LANGUE_SECONDAIRE="eng"
```

| Réglage | Rôle |
|---|---|
| `SEUIL_COUVERTURE` | % du film en dessous duquel les sous-titres sont considérés comme coupés |
| `SEUIL_FORCEE` | Nombre de sous-titres en dessous duquel une piste (film de plus de 20 min) est considérée comme forcée |
| `LANGUE_PRINCIPALE` | Langue dans laquelle des sous-titres complets sont attendus |
| `LANGUE_SECONDAIRE` | Si elle est absente, simple remarque |

Ne pas ajouter `set -u` au script : avec le Bash 3.2 de macOS, il le fait planter sur les listes vides.

## ⏱️ Durée

Chaque fichier est lu deux fois au maximum. Compter environ 47 minutes pour 670 fichiers sur un NAS avec disques durs. C'est plus lent depuis un PC à travers le réseau.

## ⚠️ Limites

- La langue audio est lue dans l'étiquette de la piste : une piste audio française sans langue indiquée (`und`) sera considérée comme étrangère.
- Les fautes de frappe dans les noms de fichiers ne sont pas détectées.
- Lancé avec `sudo`, le rapport appartient à `root` : il reste lisible par tous, mais il faut `sudo` pour le supprimer ou le modifier.

## 🔒 Sécurité

Le script est en lecture seule : il ne modifie, ne déplace et ne supprime aucun fichier vidéo. Ses fichiers de travail sont créés dans un dossier temporaire supprimé à la fin.
