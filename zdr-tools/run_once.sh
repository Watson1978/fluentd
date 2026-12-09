#!/bin/sh
# Run the zero_downtime_restart test once and print one summary line.
# Usage (in a fluentd checkout whose test is patched by patch_dump.py):
#   run_once.sh <run-number> <dump-dir>
# ZDR_WRAP: optional command prefix (e.g. "taskpolicy -b" on macOS to run on the efficiency cores).
n=$1; dir=$2
mkdir -p "$dir"
log="$dir/run-$n.log"

# The new supervisor of the previous run can keep the RPC port for a while after the test ends.
i=0
until ruby -rsocket -e 'begin; TCPServer.new("127.0.0.1", 24444).close; rescue SystemCallError; exit 1; end'; do
  i=$((i + 1))
  [ $i -ge 60 ] && break
  sleep 1
done

ZDR_DUMP_DIR="$dir" perl -e 'alarm 240; exec @ARGV' $ZDR_WRAP bundle exec ruby -w -rnet/http -Ilib:test -Eascii-8bit:ascii-8bit "$PWD/test/command/test_fluentd.rb" -n "/should restart with zero downtime/" > "$log" 2>&1
rc=$?
summary=$(grep -E "^[0-9]+ tests," "$log" | tail -1)
dump=$(grep -o "ZDR_DUMP [^ ]*" "$log" | head -1)
missing=$(ruby -e 'l = File.read(ARGV[0])[/ZDR_DUMP \S+ missing=(.*)$/, 1]; puts(l ? eval(l).map { |k, v| "#{k}=#{v.size > 20 ? "all(#{v.size})" : v.inspect}" }.join(" ") : "")' "$log" 2>/dev/null)
echo "run=$n rc=$rc $summary $dump $missing"
