#!/bin/sh
# The workspace index follows the disk: a copy of fixtures/modules is the workspace; after
# the first workspace/symbol has built the index, a file gets a new function, a file is
# created and one is deleted, and the client says so (workspace/didChangeWatchedFiles). The
# next workspace/symbol must find the new symbols, not the deleted file's, and must have
# scanned only the two files that changed (the server's --verbose log says how many).
cd "$(dirname "$0")/.." || exit 1
root=$(pwd)
server=$root/target/bin/eider-analyzer
wire=$root/target/bin/lsp-wire
T=$root/target/tests
W=$T/index-ws
rm -rf "$W"
mkdir -p "$T"
cp -R tests/fixtures/modules "$W"
{
  echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"processId":null,"rootUri":"file://${ROOT}","capabilities":{}}}'
  echo '{"jsonrpc":"2.0","method":"initialized","params":{}}'
  echo '{"jsonrpc":"2.0","id":2,"method":"workspace/symbol","params":{"query":"added"}}'
  echo '{"jsonrpc":"2.0","id":3,"method":"workspace/symbol","params":{"query":"count"}}'
} > "$T/index1.jsonl"
{
  echo '{"jsonrpc":"2.0","method":"workspace/didChangeWatchedFiles","params":{"changes":[{"uri":"file://${ROOT}/util.ei","type":2},{"uri":"file://${ROOT}/extra.ei","type":1},{"uri":"file://${ROOT}/lib/stock.ei","type":3}]}}'
  echo '{"jsonrpc":"2.0","id":4,"method":"workspace/symbol","params":{"query":"added"}}'
  echo '{"jsonrpc":"2.0","id":5,"method":"workspace/symbol","params":{"query":"count"}}'
  echo '{"jsonrpc":"2.0","id":6,"method":"shutdown"}'
  echo '{"jsonrpc":"2.0","method":"exit"}'
} > "$T/index2.jsonl"
"$wire" frame "$W" < "$T/index1.jsonl" > "$T/index1.in"
"$wire" frame "$W" < "$T/index2.jsonl" > "$T/index2.in"
: > "$T/index.raw"
{
  cat "$T/index1.in"
  # the disk changes once the first answers are out (at most 60 s)
  n=0
  while ! grep -q '"id":3,' "$T/index.raw" && [ $n -lt 600 ]; do sleep 0.1; n=$((n + 1)); done
  printf '\npub fn added_here() -> i32 { 1 }\n' >> "$W/util.ei"
  printf 'pub fn added_new() -> i32 { 2 }\n' > "$W/extra.ei"
  rm "$W/lib/stock.ei"
  cat "$T/index2.in"
} | "$server" --verbose > "$T/index.raw" 2> "$T/index.err"
code=$?
"$wire" deframe "$W" < "$T/index.raw" > "$T/index.got"
fail=0
[ "$code" = 0 ] || { echo "FAIL index: exit $code"; fail=1; }
grep -q '"id":2,"result":\[\]' "$T/index.got" || { echo "FAIL index: a symbol named added before there is one"; fail=1; }
grep -q '"id":3,"result":\[{"name":"count"' "$T/index.got" || { echo "FAIL index: no symbol count of lib/stock.ei"; fail=1; }
grep '"id":4,' "$T/index.got" | grep '"name":"added_here"' | grep -q '"name":"added_new"' || { echo "FAIL index: the changed and the new file's symbols are not found"; fail=1; }
grep -q '"id":5,"result":\[\]' "$T/index.got" || { echo "FAIL index: a deleted file's symbol is still found"; fail=1; }
first=$(sed -n 's/.*indexed \([0-9]*\) files (\([0-9]*\) scanned).*/\1 \2/p' "$T/index.err" | sed -n 1p)
second=$(sed -n 's/.*indexed \([0-9]*\) files (\([0-9]*\) scanned).*/\1 \2/p' "$T/index.err" | sed -n 2p)
[ "$first" = "7 7" ] || { echo "FAIL index: the first walk indexed and scanned '$first' files, expected '7 7'"; fail=1; }
[ "$second" = "7 2" ] || { echo "FAIL index: the second walk indexed and scanned '$second' files, expected '7 2'"; fail=1; }
[ "$(grep -c 'indexed .* files' "$T/index.err")" = 2 ] || { echo "FAIL index: not two walks"; fail=1; }
[ $fail = 0 ] && echo "ok   index (7 files; after a change, a new file and a deleted one: 2 scanned)"
exit $fail
