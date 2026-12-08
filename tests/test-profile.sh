#!/bin/bash
# Real Unison + bootbridge.prf on fake folders (nothing of the user's data).
# shellcheck disable=SC2010  # the test folders only contain file names chosen by this test
HERE=$(cd "$(dirname "$0")" && pwd); P=${1:-$HERE/../bootbridge.prf}; T=$(mktemp -d); export UNISON=$T/u; mkdir -p $UNISON $T/L $T/R $T/bk; cp "$P" $UNISON/bootbridge.prf
U() { unison bootbridge -root $T/L -root $T/R -backupdir $T/bk -logfile $T/log -batch -ui text -silent >/dev/null 2>&1; echo $?; }
ok=0; ko=0; check() { if [ "$2" = "$3" ]; then echo "OK   $1"; ok=$((ok+1)); else echo "FAIL $1 (expected $3, got $2)"; ko=$((ko+1)); fi; }
echo a > $T/L/a.txt; mkdir $T/L/d; echo b > $T/L/d/b.txt; echo w > $T/R/w.txt
check "1 no markers: fatal" "$(U)" 3
touch $T/L/.bootbridge-root $T/R/.bootbridge-root
check "2 first sync" "$(U)" 0
check "2 merged both ways" "$(cat $T/R/a.txt $T/R/d/b.txt $T/L/w.txt | tr -d '\n')" "abw"
sleep 1; echo a2 > $T/L/a.txt; check "3 modification" "$(U)/$(cat $T/R/a.txt)" "0/a2"
check "3 old version backed up" "$(cat $T/bk/a.txt 2>/dev/null || cat $T/bk/*a.txt* 2>/dev/null | head -1)" "a"
rm $T/R/w.txt; check "4 deletion propagates" "$(U)/$([ -e $T/L/w.txt ] && echo still || echo gone)" "0/gone"
check "4 deleted file in backup" "$(ls $T/bk | grep -c w.txt)" 1
sleep 1; echo L > $T/L/a.txt; echo R > $T/R/a.txt; check "5 conflict skipped" "$(U)/$(cat $T/L/a.txt)$(cat $T/R/a.txt)" "1/LR"
cp -p $T/L/a.txt $T/R/a.txt; U >/dev/null
touch '$T/L/~$lock.docx' 2>/dev/null; touch "$T/L/~\$doc.docx" "$T/L/.~lock.x.odt#" "$T/L/Thumbs.db"
check "6 lock files ignored" "$(U)/$(ls -A $T/R | grep -c -e '^~\$' -e '^\.~lock' -e Thumbs)" "0/0"
rm $T/R/.bootbridge-root; check "7 marker missing on one side: fatal, nothing deleted" "$(U)/$(ls $T/L | wc -l)" "3/4"
touch $T/R/.bootbridge-root; mv $T/R $T/R.bak; mkdir $T/R; touch $T/R/.bootbridge-root
check "8 replica emptied, marker kept: deletion propagates, files are in the backup" "$(U)/$(ls $T/L | grep -c -e a.txt -e "^d$")/$(cat $T/bk/d/b.txt $T/bk/a.txt 2>/dev/null | tr -d "\n")" "0/0/bL"
echo "--- $ok OK, $ko FAIL"; rm -rf $T
