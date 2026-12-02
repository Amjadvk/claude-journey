#!/bin/zsh
# usage: ./bench.sh <label> — samples CPU of wallpaper processes + WindowServer for ~10s
top -l 6 -s 2 -stats pid,cpu,command 2>/dev/null | awk -v label="$1" '
  /^PID/ {n++} n>1 && ($3 ~ /WebKit|ClaudeMeadow/) {app[n]+=$2} n>1 && ($3 ~ /WindowServer/) {ws[n]+=$2}
  END { a=0; w=0; c=0; for (k=2;k<=n;k++) { a+=app[k]; w+=ws[k]; c++ } printf "%-28s app %5.1f%%   WindowServer %5.1f%%\n", label, a/c, w/c }'
