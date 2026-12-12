#!/usr/bin/env bash
# Vérifie les sous-titres des vidéos et écrit un rapport à côté du script
# Usage : sudo bash verif_soustitres_rapport.sh <fichier ou dossier> [...]

# Dossier du script

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  cible=$(readlink "$SOURCE")
  case "$cible" in /*) SOURCE="$cible" ;; *) SOURCE="$(dirname "$SOURCE")/$cible" ;; esac
done
DOSSIER_SCRIPT=$(cd "$(dirname "$SOURCE")" && pwd)

# Emplacement du rapport

RAPPORT=""
for d in "$DOSSIER_SCRIPT" "${HOME:-/tmp}" "${TMPDIR:-/tmp}" /tmp; do
  if touch "$d/.test_ecriture_$$" 2>/dev/null; then rm -f "$d/.test_ecriture_$$"; RAPPORT="$d/rapport_soustitres.txt"; break; fi
done

# Dossier de travail temporaire

TMP=$(mktemp -d 2>/dev/null || mktemp -d -t verifst)
trap 'arrete_barre; rm -rf "$TMP"' EXIT

# Seuils

SEUIL_COUVERTURE=85
SEUIL_FORCEE=50

# Langues attendues

LANGUE_PRINCIPALE="fre"
LANGUE_SECONDAIRE="eng"

# Compteurs

nb_ok=0; nb_inc=0; nb_pb=0; nb_info=0
declare -a liste_pb=() liste_inc=()

# Passe en minuscules

minuscules() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# Taille d'un fichier

taille_fichier() { stat -c %s "$1" 2>/dev/null || stat -f %z "$1" 2>/dev/null || wc -c < "$1" | tr -d ' '; }

# Uniformise les codes de langue

norm_lang() {
  local l; l=$(minuscules "$1")
  case "$l" in
    fre|fra|fr|french|français|francais) echo fre ;;
    eng|en|english|anglais) echo eng ;;
    "") echo und ;;
    *) echo "$l" ;;
  esac
}

# Nom lisible d'une langue

nom_langue() { case "$1" in fre) echo "français";; eng) echo "anglais";; *) echo "$1";; esac; }

# Secondes -> hh:mm:ss

hms() { awk -v s="$1" 'BEGIN{s=int(s); printf "%02d:%02d:%02d", s/3600, (s%3600)/60, s%60}'; }

# Détecte un encodage cassé

encodage_casse() { grep -q -E 'Ã[©¨ª§ ]|â€|�' "$1"; }

# Analyse d'une vidéo

check_file() {
  local f="$1" base dur
  base=$(basename "$f")
  local -a problemes=() incomplets=() infos=() pistes=()
  local complets=" " forcees=" "

  # Durée

  etape "📖 infos"
  dur=$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$f" </dev/null)
  dur=${dur%.*}; [[ "$dur" =~ ^[0-9]+$ ]] || dur=0

  # Langues audio

  local audio_fr=0 alangs="" a
  while IFS= read -r a; do alangs+="$(norm_lang "$a") "; done < <(
    ffprobe -v error -select_streams a -show_entries stream_tags=language -of csv=p=0 "$f" </dev/null)
  if [ -n "${alangs// /}" ] && ! grep -qvw fre <<< "$(tr ' ' '\n' <<< "$alangs" | sed '/^$/d')"; then
    audio_fr=1
  fi

  # Nommage des épisodes

  if [[ "$base" =~ [Ss][0-9]+[Ee]0[0-9]{2}[^0-9] ]]; then
    infos+=("nommage : numéro d'épisode sur 3 chiffres avec un zéro en trop (ex. E010 au lieu de E10)")
  elif [[ "$base" =~ [Ss][0-9]+\ ?[Ee][Pp][0-9] ]]; then
    infos+=("nommage : format « EP » non standard, préférer S01E01")
  elif [[ "$base" =~ [Ss][0-9]+[Ee][0-9][^0-9] ]]; then
    infos+=("nommage : numéro d'épisode sans zéro devant (ex. E1 au lieu de E01), l'ordre alphabétique sera faux")
  fi

  # Pistes de sous-titres

  local liste
  liste=$(ffprobe -v error -select_streams s \
            -show_entries stream=index,codec_name:stream_tags=language:stream_disposition=forced \
            -of compact=p=0 "$f" </dev/null |
          awk -F'|' '{i="";c="";l="und";fo=0
                      for(k=1;k<=NF;k++){split($k,kv,"=")
                        if(kv[1]=="index")i=kv[2]; else if(kv[1]=="codec_name")c=kv[2]
                        else if(kv[1]=="tag:language")l=kv[2]; else if(kv[1]=="disposition:forced")fo=kv[2]}
                      print i"|"c"|"l"|"fo}')

  # Décodage des pistes

  etape "🔎 décodage"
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

  # Extraction des pistes texte

  etape "📝 extraction"
  local -a args=()
  while IFS='|' read -r idx codec lang forced; do
    [ -z "$idx" ] && continue
    case "$codec" in subrip|ass|ssa|mov_text|webvtt|text)
      args+=(-map "0:$idx" -c:s srt "$TMP/p$idx.srt") ;;
    esac
  done <<< "$liste"
  rm -f "$TMP"/p*.srt
  [ ${#args[@]} -gt 0 ] && ffmpeg -nostdin -v error -y -i "$f" "${args[@]}" 2>/dev/null

  # Analyse de chaque piste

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

  # Erreurs de décodage

  [ "$nerr" -gt 0 ] && problemes+=("erreurs de lecture pendant le décodage ($nerr) : $(head -1 "$TMP/err")")

  # Sous-titres externes

  etape "📂 externes"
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

      # Langue d'après le nom du fichier

      local suffixe el
      suffixe=${s#"${f%.*}"}
      el=$(tr '.' '\n' <<< "$suffixe" | sed -n '2p')
      el=$(norm_lang "$el")
      if grep -qi forced <<< "$suffixe"; then forcees+="$el "; pistes+=("externe:$el(forcée)")
      else complets+="$el "; pistes+=("externe:$el"); fi
    fi
  done

  # Langues disponibles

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

  # Verdict

  if [ ${#problemes[@]} -gt 0 ]; then
    nb_pb=$((nb_pb+1)); liste_pb+=("$base")
    echo "❌ [PROBLÈME]  $base"
  elif [ ${#incomplets[@]} -gt 0 ]; then
    nb_inc=$((nb_inc+1)); liste_inc+=("$base")
    echo "🟠 [INCOMPLET] $base — sous-titres : ${pistes[*]:-aucun}"
  else
    nb_ok=$((nb_ok+1))
    echo "✅ [OK]        $base — sous-titres : ${pistes[*]:-aucun}"
  fi
  local p
  for p in "${problemes[@]}";  do echo "    🔴 $p"; done
  for p in "${incomplets[@]}"; do echo "    ⚠️  $p"; done
  for p in "${infos[@]}";      do echo "    💡 $p"; done
  [ ${#infos[@]} -gt 0 ] && nb_info=$((nb_info+1))
  return 0
}

# Affiche et ajoute au rapport

ecrire() { cat "$@" | tee -a "$RAPPORT"; }

# Barre de progression

BARRE=0; [ -t 2 ] && BARRE=1
TICKER=""
barre() {
  [ "$BARRE" -eq 1 ] || return 0
  local fait=$1 tot=$2 n=$3 nt=$4 nom=$5 debut_f=$6 cols larg=15 pct plein eta="--:--:--" el et="" ef
  cols=$(tput cols 2>/dev/null || echo 80)
  [ "$tot" -gt 0 ] && pct=$(( fait * 100 / tot )) || pct=0
  plein=$(( pct * larg / 100 ))
  el=$(( $(date +%s) - DEBUT ))
  [ "$fait" -gt 0 ] && eta=$(hms "$(awk -v e="$el" -v f="$fait" -v t="$tot" 'BEGIN{print e*(t-f)/f}')")
  local b; b=$(printf '%*s' "$plein" '' | tr ' ' '#')$(printf '%*s' $((larg-plein)) '' | tr ' ' '-')
  [ -f "$TMP/etape" ] && et=$(cat "$TMP/etape")
  ef=$(hms $(( $(date +%s) - debut_f )))
  local txt; txt=$(printf '[%s] %3d%% %d/%d reste ~%s | %s %s | %s' "$b" "$pct" "$n" "$nt" "$eta" "$et" "$ef" "$nom")
  printf '\r\033[K%s' "${txt:0:$((cols-4))}" >&2
}

# Étape en cours

etape() { printf '%s' "$1" > "$TMP/etape"; }

# Rafraîchit la barre chaque seconde

demarre_barre() {
  [ "$BARRE" -eq 1 ] || return 0
  ( while :; do barre "$@"; sleep 1; done ) &
  TICKER=$!
}

# Arrête le rafraîchissement

arrete_barre() {
  if [ -n "$TICKER" ]; then kill "$TICKER" 2>/dev/null; wait "$TICKER" 2>/dev/null; TICKER=""; fi
  efface_barre
}

# Efface la barre

efface_barre() { [ "$BARRE" -eq 1 ] && printf '\r\033[K' >&2; return 0; }

# Programme principal

main() {

  # En-tête du rapport

  : > "$RAPPORT"
  { echo "🎬 Vérification des sous-titres — $(date '+%d/%m/%Y %H:%M')"; echo; } | ecrire

  # Liste des vidéos

  local -a fichiers=()
  local arg v
  for arg in "$@"; do
    if [ -d "$arg" ]; then
      while IFS= read -r -d '' v; do fichiers+=("$v"); done < <(
        find "$arg" -type f \( -iname '*.mkv' -o -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.avi' -o -iname '*.mov' \) -print0 | sort -z)
    elif [ -f "$arg" ]; then
      fichiers+=("$arg")
    else
      echo "❓ [INTROUVABLE] $arg" | ecrire
    fi
  done

  # Taille totale

  local total=0 fait=0 n=0 nt=${#fichiers[@]} taille
  for v in "${fichiers[@]}"; do total=$(( total + $(taille_fichier "$v") )); done
  DEBUT=$(date +%s)

  # Analyse des vidéos

  for v in "${fichiers[@]}"; do
    n=$((n+1))
    etape "⏳ démarrage"
    demarre_barre "$fait" "$total" "$n" "$nt" "$(basename "$v")" "$(date +%s)"
    check_file "$v" > "$TMP/sortie"
    arrete_barre
    ecrire "$TMP/sortie"
    fait=$(( fait + $(taille_fichier "$v") ))
  done
  efface_barre

  # Résumé

  {
    echo
    echo "==================== 📊 RÉSUMÉ ===================="
    echo "Bilan : ✅ $nb_ok OK, 🟠 $nb_inc incomplet(s), ❌ $nb_pb avec problème(s), 💡 $nb_info avec remarque(s) — ⏱️  durée $(hms $(( $(date +%s) - DEBUT )))"
    if [ ${#liste_pb[@]} -gt 0 ]; then
      echo; echo "❌ À corriger en priorité (PROBLÈME) :"
      printf '  - %s\n' "${liste_pb[@]}"
    fi
    if [ ${#liste_inc[@]} -gt 0 ]; then
      echo; echo "🟠 Il manque les sous-titres $(nom_langue "$LANGUE_PRINCIPALE") (INCOMPLET) :"
      printf '  - %s\n' "${liste_inc[@]}"
    fi
  } | ecrire
}

# Vérifications

[ $# -eq 0 ] && { echo "Usage : bash $0 fichier.mkv [...] | dossier"; exit 1; }
for outil in ffprobe ffmpeg; do
  command -v "$outil" >/dev/null || { echo "❌ $outil n'est pas installé (paquet « ffmpeg »)"; exit 1; }
done
[ -n "$RAPPORT" ] || { echo "❌ Aucun dossier accessible en écriture pour le rapport" >&2; exit 1; }
main "$@"

# Fin

if [ -s "$RAPPORT" ]; then
  echo
  echo "📄 Rapport enregistré : $RAPPORT"
  if [ "$(dirname "$RAPPORT")" != "$DOSSIER_SCRIPT" ]; then
    echo "⚠️  (dossier du script $DOSSIER_SCRIPT non accessible en écriture, rapport placé ailleurs : relance le script avec sudo)"
  fi

  # Copie de secours dans /tmp

  SECOURS="${TMPDIR:-/tmp}"; SECOURS="${SECOURS%/}/rapport_soustitres.txt"
  if [ "$RAPPORT" != "$SECOURS" ]; then
    if cp "$RAPPORT" "$SECOURS" 2>/dev/null && chmod a+r "$SECOURS" 2>/dev/null; then
      echo "💾 Copie de secours : $SECOURS"
    else
      echo "⚠️  Copie de secours impossible dans $SECOURS" >&2
    fi
  fi
else
  echo "❌ ATTENTION : impossible d'écrire le rapport ($RAPPORT)" >&2
fi
