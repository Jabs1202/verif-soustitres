# verif-soustitres

Script Bash qui vérifie que les sous-titres d'une bibliothèque vidéo (Jellyfin, Plex, NAS…) sont **réellement présents et lisibles**.

Il ne se contente pas de lire les métadonnées : il **décode chaque piste de sous-titres** avec ffmpeg, comme le ferait un lecteur, puis donne un verdict par fichier avec sa justification.

## Ce que le script détecte

- Pistes de sous-titres déclarées mais vides ou corrompues
- Sous-titres qui s'arrêtent avant la fin du film
- Pistes « forcées » uniquement (seuls les passages en langue étrangère sont traduits)
- Absence de sous-titres dans la langue principale (français par défaut)
- Texte avec un encodage cassé (`Ã©` à la place de `é`)
- Films en langue étrangère sans aucun sous-titre
- Numérotation d'épisodes mal formée (`E010`, `E1`, `EP1`)

Les films dont l'audio est uniquement en français ne sont pas signalés : ils n'ont pas besoin de sous-titres.

Formats pris en charge : `.mkv`, `.mp4`, `.m4v`, `.avi`, `.mov`, sous-titres texte (SRT, ASS, WebVTT, mov_text) et image (PGS des Blu-ray, VobSub des DVD), ainsi que les fichiers externes (`Film.fr.srt`…).

## Prérequis

- Linux avec Bash 4 ou plus
- `ffmpeg` et `ffprobe`

```bash
sudo apt install ffmpeg
```

## Installation

```bash
git clone https://github.com/TON-PSEUDO/verif-soustitres.git
cd verif-soustitres
```

## Utilisation


```bash
bash verif_soustitres_rapport.sh .
```

Attention de mettre le fichier .sh dans le dossier où il y a les médias à analyser.
Le script parcourt le dossier et tous ses sous-dossiers.

On peut aussi lui donner un ou plusieurs fichiers :

```bash
bash verif_soustitres_rapport.sh "Film 1.mkv" "Film 2.mkv"
```

Pour une grosse bibliothèque, le lancer en arrière-plan (il continue même si le terminal est fermé) :

```bash
nohup bash verif_soustitres_rapport.sh /chemin/vers/films > /dev/null 2>&1 &
tail -f rapport_soustitres.txt
```

## Résultat

Une barre de progression s'affiche pendant l'analyse, puis le rapport est enregistré dans `rapport_soustitres.txt` :

- le dossier personnel, puis dans `/tmp` si le dossier n'est pas accessible en écriture ;
- une copie est faite dans `/DATA/Documents` dans le dossier (ZimaOS).

Le chemin exact est affiché à la fin.

Exemple :

```
[PROBLÈME]  Drive.mkv
    ✗ aucun sous-titre, ni intégré ni externe, alors que l'audio n'est pas en français (audio : eng)
[PROBLÈME]  Ballerina.mkv
    ✗ aucune piste complète : seulement des pistes forcées (fre), les dialogues ne sont pas sous-titrés
[INCOMPLET] Game Of Thrones S07E01.mkv — sous-titres : eng fre(forcée:12)
    ! pas de sous-titres français complets (seulement une piste forcée)
[OK]        Avatar.mkv — sous-titres : eng fre
[OK]        Les Tontons Flingueurs.mkv — sous-titres : aucun
    ℹ audio uniquement en français : pas de sous-titres nécessaires

==================== RÉSUMÉ ====================
Bilan : 224 OK, 12 incomplet(s), 36 avec problème(s), 30 avec remarque(s) — durée 00:47:10
```

| Verdict | Signification |
|---|---|
| `OK` | Sous-titres complets dans la langue principale, ou audio déjà en français |
| `INCOMPLET` | Sous-titres utilisables, mais pas dans la langue principale |
| `PROBLÈME` | Aucun sous-titre complet, piste vide, corrompue ou coupée, encodage cassé |
| `ℹ` | Remarque sans gravité (langue secondaire absente, nommage…) |

## Configuration

En haut du script :

```bash
LANGUE_PRINCIPALE="fre"   # sous-titres complets attendus
LANGUE_SECONDAIRE="eng"   # si absente : simple remarque
SEUIL_COUVERTURE=85       # % du film en dessous duquel les sous-titres sont considérés comme coupés
SEUIL_FORCEE=50           # nombre de sous-titres en dessous duquel une piste est considérée comme forcée
```

## Durée

Chaque fichier est lu deux fois au maximum. Compter environ 47 minutes pour 670 fichiers sur un NAS avec disques durs. C'est plus lent depuis un PC à travers le réseau.

## Limites

- La langue audio est lue dans l'étiquette de la piste : une piste audio française sans langue indiquée (`und`) sera considérée comme étrangère.
- Les fautes de frappe dans les noms de fichiers ne sont pas détectées.

## Sécurité

Le script est en lecture seule : il ne modifie, ne déplace et ne supprime aucun fichier vidéo. Ses fichiers de travail sont créés dans un dossier temporaire supprimé à la fin.
