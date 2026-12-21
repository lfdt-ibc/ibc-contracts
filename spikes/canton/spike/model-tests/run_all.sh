#!/usr/bin/env bash
# Runs every model test in sequence (each rebuilds from scratch). Logs: out/<test>.log
cd "$(dirname "$0")"
mkdir -p out
for t in ${@:-t01 t02 t03 t04 t05 t06 t07 t08 t09 t10 t11 t12 t13 t14}; do
  echo "===== $t $(date -u +%H:%M:%S)"
  tests/$t.sh > out/$t.log 2>&1; echo "exit=$?" >> out/$t.log
  grep -E "^(RESULT|exit=)" out/$t.log | sort -u | head -40
done
