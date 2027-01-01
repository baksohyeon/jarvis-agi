export PATH="$PATH:/opt/homebrew/bin"
echo "## hw"; sysctl -n machdep.cpu.brand_string hw.memsize; sw_vers -productVersion; uptime
echo "## audio"; system_profiler SPAudioDataType 2>/dev/null | grep -E '^        [^ ].*:$|Default (Input|Output)|SampleRate|Transport|Channels'
echo "## processes"; ps -axo lstart,command | grep -E 'converse|duplex|bin/jarvis|claude --model|hologram' | grep -v grep | cut -c1-220
echo "## repos"; for p in $(ps -axo command | grep -oE '/[^ ]+/bin/(jarvis|converse)\b' | sort -u); do d=$(dirname $(dirname $p)); echo $d; git -C $d remote get-url origin; git -C $d log --format='%h %ci %s' -3; git -C $d status --short | head; done
echo "## data"; S=$HOME/.local/share/jarvis-tts; ls $S; cat $S/mic.json; echo; tail -200 $S/latency.jsonl 2>/dev/null > /dev/stdout | python3 -c 'import sys,json,statistics as s
r=[json.loads(l) for l in sys.stdin]
r=[x for x in r if x.get("felt")]
print(len(r), {k:round(s.median([x.get(k,0) for x in r]),2) for k in ("recognise","deliver","brain","voice","felt")} if r else "")'
echo "## claude"; claude --version
