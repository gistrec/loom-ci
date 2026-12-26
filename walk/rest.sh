# rest NAME [SECONDS] : a picture, the use at rest, then a stack profile taken by the host
rest() {
  hover 1270 795 1; sleep ${SETTLE:-6}; shot "$1"
  python3 /walk-lib/rest.py "$1" ${2:-30} "$OUT"
  if [ -z "$NOPERF" ]; then
    echo "$1" > /walk/ask; for i in $(seq 90); do [ -f /walk/ask ] || break; sleep 1; done
  fi
}
