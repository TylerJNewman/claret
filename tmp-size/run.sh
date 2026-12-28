set -u
ROOM='-Wl,-rename_section,__TEXT,__cstring,__DATA_CONST,__cstring -Wl,-rename_section,__TEXT,__const,__DATA_CONST,__const_text'
one() { # name ref drop room
  D=/tmp/v/$1; mkdir -p $D; git archive $2 | tar x -C $D; mkdir -p $D/blood/.blood; cp -r blood/.blood/pkgs $D/blood/.blood/ 2>/dev/null
  if [ -n "$3" ]; then for x in $3; do rm -r $D/blood/cartridges/$x; sed -i '' "/ ${x}_cartridge/d" $D/blood/cartridges.blood; done; fi
  sed -i '' '/" test$/d;/" check$/d' $D/build.sh
  [ -n "$4" ] && sed -i '' "s#-Wl,-objc_stubs_small#-Wl,-objc_stubs_small $ROOM#" $D/build.sh
  (cd $D && bash build.sh) > $D.log 2>&1 || tail -5 $D.log
  A=$(stat -f %z $D/blood/claret); B=$(stat -f %z $D/blood/libclaret_ui.dylib); echo "SIZE $1 claret=$A dylib=$B total=$((A+B))"
}
M=origin/main; X=origin/claude/clipboard-and-emoji
one main $M "" ""; one mainroom $M "" y; one mine $X "" ""; one mineroom $X "" y; one noclips $X clips ""; one noemoji $X emoji ""
one base $X "clips emoji" ""
for n in main mine; do echo "== $n"; size -m /tmp/v/$n/blood/claret | grep -E "Segment|Section" ; size -m /tmp/v/$n/blood/libclaret_ui.dylib | grep -E "Segment|Section"; done
