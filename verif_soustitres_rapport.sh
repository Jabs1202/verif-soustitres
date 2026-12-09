#!/usr/bin/env bash
# verif_soustitres_rapport.sh
# Vérifie que les sous-titres des vidéos sont réellement présents et lisibles
# en DÉCODANT les pistes (pas en lisant les métadonnées).
# Donne un verdict par fichier, avec la justification :
#   OK        : sous-titres complets dans la langue principale (ou audio déjà en français)
#   INCOMPLET : sous-titres utilisables mais il manque la langue principale
#   PROBLÈME  : aucun sous-titre complet, piste vide/corrompue/coupée, encodage cassé
# Une piste « forcée » (seulement les passages en langue étrangère) ne compte PAS
# comme des sous-titres complets.
#
# Usage : bash verif_soustitres_rapport.sh fichier.mkv [autre.mp4 ...]
#         bash verif_soustitres_rapport.sh /chemin/vers/dossier
# Résultat : affichage à l'écran + rapport_soustitres.txt (dans le dossier courant)
#
# Ne modifie aucun fichier vidéo.

set -u
# Le rapport va dans le dossier courant ; si on ne peut pas y écrire, dans le dossier personnel, sinon /tmp
for d in "$PWD" "${HOME:-/tmp}" /tmp; do
  if touch "$d/.test_ecriture_$$" 2>/dev/null; then rm -f "$d/.test_ecriture_$$"; RAPPORT="$d/rapport_soustitres.txt"; break; fi
done
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

SEUIL_COUVERTURE=85   # % : en dessous, les sous-titres s'arrêtent trop tôt
SEUIL_FORCEE=50       # nb de sous-titres : en dessous (film > 20 min) = piste "forcée" probable

LANGUE_PRINCIPALE="fre"   # sous-titres complets attendus dans cette langue
LANGUE_SECONDAIRE="eng"   # si absente : simple remarque

nb_ok=0; nb_inc=0; nb_pb=0; nb_info=0
declare -a liste_pb=() liste_inc=()

# Uniformise les codes de langue : fra/fr/french -> fre, en/english -> eng
norm_lang() {
  case "${1,,}" in
    fre|fra|fr|french|français|francais) echo fre ;;
    eng|en|english|anglais) echo eng ;;
    "") echo und ;;
    *) echo "${1,,}" ;;
  esac
}
nom_langue() { case "$1" in fre) echo "français";; eng) echo "anglais";; *) echo "$1";; esac; }

hms() { awk -v s="$1" 'BEGIN{s=int(s); printf "%02d:%02d:%02d", s/3600, (s%3600)/60, s%60}'; }

# Détecte un texte illisible : encodage cassé (Ã©, Ã¨, â€™...) ou caractère de remplacement
encodage_casse() { grep -q -E 'Ã[©¨ª§ ]|â€|�' "$1"; }

check_file() {
  local f="$1" base dur
  base=$(basename "$f")
  local -a problemes=() incomplets=() infos=() pistes=()
  local complets=" " forcees=" "   # langues avec piste complète / seulement forcée

  dur=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$f" </dev/null)
  dur=${dur%.*}; [[ "$dur" =~ ^[0-9]+$ ]] || dur=0

  # Langue(s) audio : si toutes les pistes audio sont en français, pas besoin de sous-titres
  local audio_fr=0 alangs="" a
  while IFS= read -r a; do alangs+="$(norm_lang "$a") "; done < <(
    ffprobe -v error -select_streams a -show_entries stream_tags=language -of csv=p=0 "$f" </dev/null)
  if [ -n "${alangs// /}" ] && ! grep -qvw fre <<< "$(tr ' ' '\n' <<< "$alangs" | sed '/^$/d')"; then
    audio_fr=1
  fi

  # Nommage des épisodes (gêne le classement dans Jellyfin)
  if [[ "$base" =~ [Ss][0-9]+[Ee]0[0-9]{2}[^0-9] ]]; then
    infos+=("nommage : numéro d'épisode sur 3 chiffres avec un zéro en trop (ex. E010 au lieu de E10)")
  elif [[ "$base" =~ [Ss][0-9]+\ ?[Ee][Pp][0-9] ]]; then
    infos+=("nommage : format « EP » non standard, préférer S01E01")
  elif [[ "$base" =~ [Ss][0-9]+[Ee][0-9][^0-9] ]]; then
    infos+=("nommage : numéro d'épisode sans zéro devant (ex. E1 au lieu de E01), l'ordre alphabétique sera faux")
  fi

  # Liste des pistes de sous-titres : index|codec|langue|forcée
  local liste
  liste=$(ffprobe -v error -select_streams s \
            -show_entries stream=index,codec_name:stream_tags=language:stream_disposition=forced \
            -of compact=p=0 "$f" </dev/null |
          awk -F'|' '{i="";c="";l="und";fo=0
                      for(k=1;k<=NF;k++){split($k,kv,"=")
                        if(kv[1]=="index")i=kv[2]; else if(kv[1]=="codec_name")c=kv[2]
                        else if(kv[1]=="tag:language")l=kv[2]; else if(kv[1]=="disposition:forced")fo=kv[2]}
                      print i"|"c"|"l"|"fo}')

  # 1) UN SEUL passage : lecture + décodage de toutes les pistes de sous-titres
  local stats=""
  if [ -n "$liste" ]; then
    stats=$(ffprobe -v error -select_streams s -show_packets -show_frames -of compact "$f" \
              </dev/null 2>"$TMP/err" |
            awk -F'|' '
              $1=="packet"   { for(k=2;k<=NF;k++){split($k,kv,"="); if(kv[1]=="stream_index") s=kv[2]}; pk[s]++ }
              $1=="subtitle" { t="";n=0
                               for(k=2;k<=NF;k++){split($k,kv,"=")
                                 if(kv[1]=="pts_time")t=kv[2]; if(kv[1]=="num_rects")n=kv[2]}
                               if(n>0 && t!="N/A"){ d[s]++; if(!(s in f)) f[s]=t; l[s]=t } }
              END { for(s in pk) printf "%s %d %d %s %s\n", s, pk[s], d[s]+0, (s in f)?f[s]:0, (s in l)?l[s]:0 }')
  fi
  local nerr=0
  [ -s "$TMP/err" ] && nerr=$(wc -l < "$TMP/err")

  # 2) UN SEUL passage : extraction de toutes les pistes texte pour contrôler le contenu
  local -a args=()
  while IFS='|' read -r idx codec lang forced; do
    [ -z "$idx" ] && continue
    case "$codec" in subrip|ass|ssa|mov_text|webvtt|text)
      args+=(-map "0:$idx" -c:s srt "$TMP/p$idx.srt") ;;
    esac
  done <<< "$liste"
  rm -f "$TMP"/p*.srt
  [ ${#args[@]} -gt 0 ] && ffmpeg -nostdin -v error -y -i "$f" "${args[@]}" 2>/dev/null

  # 3) Analyse piste par piste
  while IFS='|' read -r idx codec lang forced; do
    [ -z "$idx" ] && continue
    local pk=0 dec=0 first=0 last=0 nom
    read -r _ pk dec first last <<< "$(grep "^$idx " <<< "$stats")"
    pk=${pk:-0}; dec=${dec:-0}; first=${first:-0}; last=${last:-0}
    lang=$(norm_lang "$lang")
    nom="piste $idx ($lang, $codec)"

    if [ "$pk" -eq 0 ]; then
      problemes+=("$nom : piste déclarée mais vide, aucune donnée de sous-titre dans le fichier")
      continue
    fi
    if [ "$dec" -eq 0 ]; then
      problemes+=("$nom : $pk paquets présents mais aucun sous-titre n'a pu être décodé (piste corrompue ou illisible)")
      continue
    fi

    local pct=0
    [ "$dur" -gt 0 ] && pct=$(awk -v a="$last" -v b="$dur" 'BEGIN{printf "%d", a*100/b}')
    local forcee=0
    if [ "$forced" = "1" ] || { [ "$dur" -gt 1200 ] && [ "$dec" -lt "$SEUIL_FORCEE" ]; }; then forcee=1; fi

    local ok_piste=1
    if [ "$forcee" -eq 1 ]; then
      forcees+="$lang "
      pistes+=("$lang(forcée:$dec)")
      ok_piste=0
    elif [ "$dur" -gt 600 ] && [ "$pct" -lt "$SEUIL_COUVERTURE" ]; then
      problemes+=("$nom : les sous-titres s'arrêtent à $(hms "$last") pour une durée de $(hms "$dur") ($pct %), la fin n'est pas sous-titrée")
      ok_piste=0
    fi

    if [ -f "$TMP/p$idx.srt" ]; then
      local lignes
      lignes=$(grep -c -- '-->' "$TMP/p$idx.srt")
      if [ "$lignes" -eq 0 ]; then
        problemes+=("$nom : le décodage ne produit aucun texte"); ok_piste=0
      elif encodage_casse "$TMP/p$idx.srt"; then
        problemes+=("$nom : texte avec encodage cassé (caractères du type « Ã© » ou « â€™ » à la place des accents)"); ok_piste=0
      fi
    fi
    if [ "$ok_piste" -eq 1 ]; then complets+="$lang "; pistes+=("$lang"); fi
  done <<< "$liste"

  [ "$nerr" -gt 0 ] && problemes+=("erreurs de lecture pendant le décodage ($nerr) : $(head -1 "$TMP/err")")

  # 4) Sous-titres externes (même nom que la vidéo)
  local s nb_ext=0
  for s in "${f%.*}"*.srt "${f%.*}"*.ass "${f%.*}"*.ssa "${f%.*}"*.vtt; do
    [ -f "$s" ] || continue
    nb_ext=$((nb_ext+1))
    local c
    c=$(grep -c -E -- '-->|^Dialogue:' "$s")
    if [ "$c" -eq 0 ]; then
      problemes+=("fichier externe $(basename "$s") : vide ou format non reconnu")
    elif encodage_casse "$s"; then
      problemes+=("fichier externe $(basename "$s") : encodage cassé (accents mal affichés)")
    else
      # langue d'après le nom : Film.fr.srt, Film.en.forced.srt...
      local suffixe el
      suffixe=${s#"${f%.*}"}
      el=$(tr '.' '\n' <<< "$suffixe" | sed -n '2p')
      el=$(norm_lang "$el")
      if grep -qi forced <<< "$suffixe"; then forcees+="$el "; pistes+=("externe:$el(forcée)")
      else complets+="$el "; pistes+=("externe:$el"); fi
    fi
  done

  # 5) Langues disponibles
  local p1="$LANGUE_PRINCIPALE" p2="$LANGUE_SECONDAIRE"
  if [ "$audio_fr" -eq 1 ]; then
    [ -z "${complets// /}" ] && infos+=("audio uniquement en français : pas de sous-titres nécessaires")
  elif [ -z "${complets// /}" ]; then
    if [ -n "${forcees// /}" ]; then
      problemes+=("aucune piste complète : seulement des pistes forcées ($(echo $forcees)), les dialogues ne sont pas sous-titrés")
    elif [ -z "$liste" ] && [ "$nb_ext" -eq 0 ]; then
      problemes+=("aucun sous-titre, ni intégré ni externe, alors que l'audio n'est pas en français (audio : $(echo ${alangs:-inconnu}))")
    else
      problemes+=("aucune piste de sous-titres utilisable")
    fi
  else
    if [[ "$complets" != *" $p1 "* ]]; then
      if [[ "$forcees" == *" $p1 "* ]]; then
        incomplets+=("pas de sous-titres $(nom_langue "$p1") complets (seulement une piste forcée)")
      else
        incomplets+=("pas de sous-titres $(nom_langue "$p1") (disponibles : $(echo $complets))")
      fi
    fi
    if [[ "$complets" != *" $p2 "* ]]; then
      infos+=("pas de sous-titres $(nom_langue "$p2") complets")
    fi
  fi

  # 6) Verdict
  if [ ${#problemes[@]} -gt 0 ]; then
    nb_pb=$((nb_pb+1)); liste_pb+=("$base")
    echo "[PROBLÈME]  $base"
  elif [ ${#incomplets[@]} -gt 0 ]; then
    nb_inc=$((nb_inc+1)); liste_inc+=("$base")
    echo "[INCOMPLET] $base — sous-titres : ${pistes[*]:-aucun}"
  else
    nb_ok=$((nb_ok+1))
    echo "[OK]        $base — sous-titres : ${pistes[*]:-aucun}"
  fi
  local p
  for p in "${problemes[@]}";  do echo "    ✗ $p"; done
  for p in "${incomplets[@]}"; do echo "    ! $p"; done
  for p in "${infos[@]}";      do echo "    ℹ $p"; done
  [ ${#infos[@]} -gt 0 ] && nb_info=$((nb_info+1))
  return 0
}

ecrire() { cat "$@" | tee -a "$RAPPORT"; }

# Barre de progression (sur stderr, uniquement dans un terminal, jamais dans le rapport)
BARRE=0; [ -t 2 ] && BARRE=1
barre() {   # barre <octets_faits> <octets_total> <n> <total> <nom>
  [ "$BARRE" -eq 1 ] || return 0
  local fait=$1 tot=$2 n=$3 nt=$4 nom=$5 cols larg=25 pct plein eta="--:--:--" el
  cols=$(tput cols 2>/dev/null || echo 80)
  [ "$tot" -gt 0 ] && pct=$(( fait * 100 / tot )) || pct=0
  plein=$(( pct * larg / 100 ))
  el=$(( $(date +%s) - DEBUT ))
  [ "$fait" -gt 0 ] && eta=$(hms "$(awk -v e="$el" -v f="$fait" -v t="$tot" 'BEGIN{print e*(t-f)/f}')")
  local b; b=$(printf '%*s' "$plein" '' | tr ' ' '#')$(printf '%*s' $((larg-plein)) '' | tr ' ' '-')
  local txt; txt=$(printf '[%s] %3d%% (%d/%d) reste ~%s  %s' "$b" "$pct" "$n" "$nt" "$eta" "$nom")
  printf '\r\033[K%s' "${txt:0:$((cols-1))}" >&2
}
efface_barre() { [ "$BARRE" -eq 1 ] && printf '\r\033[K' >&2; return 0; }

main() {
  : > "$RAPPORT"
  { echo "Vérification des sous-titres — $(date '+%d/%m/%Y %H:%M')"; echo; } | ecrire

  # Liste complète des fichiers d'abord, pour calculer la progression
  local -a fichiers=()
  local arg v
  for arg in "$@"; do
    if [ -d "$arg" ]; then
      while IFS= read -r -d '' v; do fichiers+=("$v"); done < <(
        find "$arg" -type f \( -iname '*.mkv' -o -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.avi' -o -iname '*.mov' \) -print0 | sort -z)
    elif [ -f "$arg" ]; then
      fichiers+=("$arg")
    else
      echo "[INTROUVABLE] $arg" | ecrire
    fi
  done

  local total=0 fait=0 n=0 nt=${#fichiers[@]} taille
  for v in "${fichiers[@]}"; do total=$(( total + $(stat -c %s "$v") )); done
  DEBUT=$(date +%s)

  for v in "${fichiers[@]}"; do
    n=$((n+1))
    barre "$fait" "$total" "$n" "$nt" "$(basename "$v")"
    check_file "$v" > "$TMP/sortie"
    efface_barre
    ecrire "$TMP/sortie"
    fait=$(( fait + $(stat -c %s "$v") ))
  done
  efface_barre

  {
    echo
    echo "==================== RÉSUMÉ ===================="
    echo "Bilan : $nb_ok OK, $nb_inc incomplet(s), $nb_pb avec problème(s), $nb_info avec remarque(s) — durée $(hms $(( $(date +%s) - DEBUT )))"
    if [ ${#liste_pb[@]} -gt 0 ]; then
      echo; echo "À corriger en priorité (PROBLÈME) :"
      printf '  - %s\n' "${liste_pb[@]}"
    fi
    if [ ${#liste_inc[@]} -gt 0 ]; then
      echo; echo "Il manque les sous-titres $(nom_langue "$LANGUE_PRINCIPALE") (INCOMPLET) :"
      printf '  - %s\n' "${liste_inc[@]}"
    fi
  } | ecrire
}

[ $# -eq 0 ] && { echo "Usage : bash $0 fichier.mkv [...] | dossier"; exit 1; }
command -v ffprobe >/dev/null || { echo "ffmpeg/ffprobe n'est pas installé"; exit 1; }
main "$@"
DEST="/DATA/Documents"   # dossier visible dans l'application Files de ZimaOS
if [ -s "$RAPPORT" ]; then
  echo
  echo "Rapport enregistré : $RAPPORT"
  if [ "$(dirname "$RAPPORT")" != "$DEST" ] && [ -d "$DEST" ]; then
    if cp "$RAPPORT" "$DEST/" 2>/dev/null; then
      echo "Copie disponible dans Files : $DEST/rapport_soustitres.txt"
    else
      echo "Copie vers $DEST impossible (permissions). Lance : sudo cp $RAPPORT $DEST/"
    fi
  fi
else
  echo "ATTENTION : impossible d'écrire le rapport ($RAPPORT)" >&2
fi
