# 0018 커밋과 push는 Claude가 알아서 한다

상태: 사용자 지시 (2026-11-10). "commit; remember, commit job is up to you. If there are meaningful changes exist, you can make commit easily.", "push it; push is up to you too". push 전의 절차는 2027-01-01 지시: "푸시하기 전에는 반드시 오리진에서 또는 업스트림에서 커밋을 확인하고 리베이스 한 다음 푸시하면 됩니다. 충돌의 병합은 푸시하기 전에 해결되어야 하고요."

## 결정

의미 있는 변경이 생기면 묻지 않고 커밋하고 push한다. 시점과 묶는 단위는 Claude가 정한다.

## 적용

- 작업 한 덩어리(문서 재검토, 결정 하나, 단계 하나)가 끝나면 커밋하고 push한다. 깨진 중간 상태는 커밋하지 않는다.
- push하기 전에 origin(있으면 upstream도)을 fetch해 들어온 커밋을 확인하고 그 위에 rebase한다. 충돌은 push 전에 해결한다. rebase로 새 커밋이 들어왔으면 검사를 다시 돌리고 push한다 (다시 돌리는 것은 Claude의 해석).
- 메시지 규칙은 그대로다: 접두사 없음, 첫 글자 대문자, 80자 이내.
- 이 저장소는 main에 직접 커밋해 왔다. 그대로 따른다.
- 위임은 보통의 push까지다. force push, 히스토리 재작성, 태그와 릴리스는 지시를 받고 한다 (Claude의 해석).
- 이 저장소(tars-agent)에 대한 지시다. cyber와 tars-linux는 각 저장소의 규칙을 따른다.
