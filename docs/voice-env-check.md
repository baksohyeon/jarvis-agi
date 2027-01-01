# 두 Mac의 음성 성능 비교 / Comparing voice performance on two Macs

한 Mac에서는 실시간 자막이 매끄럽고 다른 Mac에서는 늦을 때, 잘 되는 Mac의 자비스에게 이렇게 말합니다.

> 이 저장소의 docs/voice-env-check.md 를 읽고 따라 해 줘.

## 에이전트가 할 일

1. 읽기만 합니다. 설치, 수정, 재시작을 하지 않습니다.
2. `bash docs/voice-env-check.sh > /tmp/voice-env.txt` 를 실행합니다. 결과에는 이 Mac의 프로세스 목록 일부와 저장소 주소가 들어가므로, 커밋하지 말고 사용자에게만 보여 줍니다.
3. 아래 항목에 측정값으로 답합니다. 모르면 모른다고 씁니다.

| 항목 | 이 Mac |
|---|---|
| 돌고 있는 코드의 커밋과 커밋 안 된 변경 | |
| 마이크, 스피커, 샘플레이트 | |
| 칩, 메모리, macOS 버전 | |
| 지연 중앙값 (`latency.jsonl`: brain, voice, felt) | |
| 말하는 중 자막이 뜨는지, 얼마나 늦는지 | |
| 말하는 중 끼어들기가 되는지 | |

4. 코드가 같다면 `test/voice_latency.py` 가 있을 때 그 결과도 두 Mac에서 비교합니다.
