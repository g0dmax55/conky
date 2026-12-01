#!/bin/bash
# Omarchy system updates for the g0dmax55 conky dashboard.
# Arch/Omarchy only: pacman (checkupdates), AUR (yay), flatpak if installed,
# the omarchy package itself, reboot-needed and last full upgrade.
# Prints conky markup. Network checks are cached and refreshed in the
# background every $REFRESH seconds, so this returns instantly.

C1='${color1}'  # grey   labels
C2='${color2}'  # cyan   values
C3='${color3}'  # green  healthy / zero
C6='${color6}'  # red    tree / pending
C='${color}'

REFRESH=900
MAX_LIST=3
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/g0dmax55-conky"
CACHE="$CACHE_DIR/omarchy-updates"
mkdir -p "$CACHE_DIR"

refresh() {
  exec 9>"$CACHE_DIR/.lock"
  flock -n 9 || exit 0
  tmp=$(mktemp "$CACHE_DIR/.updates.XXXXXX")
  {
    echo "@pacman"
    checkupdates --nocolor 2>/dev/null
    echo "@aur"
    if pacman -Qqm 2>/dev/null | grep -q .; then
      timeout 90 yay -Qua --color never 2>/dev/null
    fi
    echo "@flatpak"
    if command -v flatpak >/dev/null; then
      timeout 60 flatpak remote-ls --updates --columns=application 2>/dev/null
    fi
  } >"$tmp"
  mv -f "$tmp" "$CACHE"
}

now=$(date +%s)
age=$(( now - $(stat -c %Y "$CACHE" 2>/dev/null || echo 0) ))
checking=0
if [[ ! -f $CACHE || $age -ge $REFRESH ]]; then
  ( refresh ) </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null
  checking=1
fi

section() { [[ -f $CACHE ]] && awk -v s="@$1" '/^@/{on=($0==s);next} on&&NF' "$CACHE"; }
pacman_list=$(section pacman)
aur_list=$(section aur)
flatpak_list=$(section flatpak)
count() { [[ -n $1 ]] && printf '%s\n' "$1" | grep -c . || echo 0; }
n_pac=$(count "$pacman_list"); n_aur=$(count "$aur_list"); n_flat=$(count "$flatpak_list")
total=$(( n_pac + n_aur + n_flat ))

br()  { printf '%s[%s%s%s]%s' "$C6" "$2" "$1" "$C6" "$C"; }   # [value] in colour $2
num() { (( $2 > 0 )) && br "$1 $2" "$C6" || br "$1 $2" "$C3"; }
ago() {
  local s=$1
  if   (( s < 3600 ));  then echo "$(( s / 60 ))m ago"
  elif (( s < 86400 )); then echo "$(( s / 3600 ))h ago"
  else echo "$(( s / 86400 ))d ago"; fi
}

version=$(omarchy-version 2>/dev/null || echo "?")
channel=$(omarchy-version-channel 2>/dev/null || echo "?")
stamp=$(date -d "@$(stat -c %Y "$CACHE" 2>/dev/null || echo "$now")" '+%d-%b %I:%M %p')

omarchy_pkg=$(printf '%s\n' "$pacman_list" | awk '$1=="omarchy"||$1=="omarchy-dev"{print $2" -> "$4; exit}')
reboot="NO"; [[ -d /usr/lib/modules/$(uname -r) ]] || reboot="YES"
last=$(grep -a "starting full system upgrade" /var/log/pacman.log 2>/dev/null | tail -1 | sed -E 's/^\[([^]]+)\].*/\1/')
last_s=$(date -d "$last" +%s 2>/dev/null || echo "")

echo "${C6}├─${C} $(br OMARCHY_UPDATES "$C2") ${C1}::${C} $(br "v$version" "$C2") $(br "$channel" "$C2") $(br "$stamp" "$C2")"

if [[ -n $omarchy_pkg ]]; then
  echo "${C6}│  ├─${C} ${C1}omarchy:${C} $(br "UPDATE $omarchy_pkg" "$C6")"
else
  echo "${C6}│  ├─${C} ${C1}omarchy:${C} $(br UP_TO_DATE "$C3")"
fi

flat=""; command -v flatpak >/dev/null && flat=" $(num flatpak "$n_flat")"
echo "${C6}│  ├─${C} ${C1}summary:${C} $(num pacman "$n_pac") $(num aur "$n_aur")$flat"

if [[ $reboot == YES ]]; then rb=$(br "reboot YES" "$C6"); else rb=$(br "reboot NO" "$C2"); fi
lu=$(br "last_upgrade ${last_s:+$(ago $(( now - last_s )))}" "$C2"); [[ -z $last_s ]] && lu=$(br "last_upgrade --" "$C2")
echo "${C6}│  ├─${C} ${C1}system:${C} $rb $lu"

if (( total > 0 )); then
  echo "${C6}│  ├─${C} ${C1}pending:${C} $(br UPDATES_AVAILABLE "$C6") $(br "total $total" "$C6")"
else
  echo "${C6}│  ├─${C} ${C1}pending:${C} $(br UP_TO_DATE "$C3") $(br "total 0" "$C3")"
fi

i=0
while IFS= read -r line; do
  [[ -z $line ]] && continue
  i=$(( i + 1 )); (( i > MAX_LIST )) && break
  set -- $line
  echo "${C6}│  ├─${C} ${C1}pending_$i:${C} $(br "$1" "$C2") ${C1}$2 -> $4${C}"
done < <(printf '%s\n%s\n' "$pacman_list" "$aur_list")
(( total > MAX_LIST )) && echo "${C6}│  ├─${C} ${C1}pending_more:${C} $(br "+$(( total - MAX_LIST ))" "$C2")"

if (( checking )); then
  echo "${C6}│  ├─${C} ${C1}checked:${C} $(br CHECKING "$C2")"
else
  echo "${C6}│  ├─${C} ${C1}checked:${C} $(br "$(ago "$age")" "$C2")"
fi
echo "${C6}└─${C}"
