# 0037 모델 구성: OpenAI 구독, DeepSeek, OpenRouter

상태: 사용자 지시 (2027-01-01). 명세에는 아직 반영하지 않았다.

## 결정

- GPT-6.3 Astra 사용을 허용한다.
- OpenAI 구독 계정이 있으면 구독으로 쓴다. 이때 나머지는 DeepSeek으로 두거나, Astra만으로 돌려도 된다.
- 구독 계정이 없으면 Astra는 OpenRouter를 거쳐 잠깐 쓰고, 나머지는 DeepSeek API를 쓴다.
- 구독 없는 구성을 먼저 만들고 구독 경로를 그 뒤에 붙인다. 구독 경로는 로그인에 브라우저가 필요해 터미널만 있는 tars-linux에서 복잡하다.
- 구독 한도에 닿으면 일반 작업은 DeepSeek으로 넘기고, 되돌릴 수 없는 일의 심사는 기다린다 (Claude의 추천안을 사용자가 받음). 착수서 검토와 막힘의 처방은 정하지 않았다.

| 역할 | 구독 + DeepSeek | 구독만 | 구독 없음 |
|---|---|---|---|
| 일반 작업 | DeepSeek | Astra (구독) | DeepSeek |
| 드문 판단(심사, 검토, 막힘) | Astra (구독) | Astra (구독) | Astra (OpenRouter) |

역할을 나눈 줄은 Claude의 안이다 (docs/ideas/orchestration.md).

## 확인한 것 (2027-01-01)

구독 경로 (공식 문서, 로그인해 보지 않았다):

- "Sign in with ChatGPT"의 ChatGPT plan usage. preview다. 오픈소스와 로컬에서 도는 앱이 대상이다. tars-agent는 공개 저장소이고 BSD-3이다.
- OAuth 인가 코드와 PKCE, 127.0.0.1 콜백. client secret은 없고 첫 등록에서 client_id를 받는다.
- `POST https://api.openai.com/v1/responses`만 적혀 있다. `store: false`, `stream: true`. system 메시지는 거절되고 `instructions`나 developer 메시지를 쓴다. `max_output_tokens`, `temperature`는 지원하지 않는다. 함수 도구는 namespace나 `additional_tools` 입력 항목으로 준다.
- 쓸 수 있는 모델은 로그인한 뒤 `GET /v1/models`로 본다. 읽은 문서에 gpt-6.3-astra는 나오지 않는다.
- 브라우저 없는 기기는, 브라우저 있는 기기에서 로그인한 자격 파일을 SSH 같은 안전한 길로 옮긴다. device code 방식은 찾지 못했다.
- 갱신 토큰은 돌아가며 바뀌므로 프로세스 여럿이 동시에 갱신하지 않게 한 줄로 세운다.
- 한도에 닿으면 429 `subscription_sharing_usage_limit_exceeded`다. OpenAI가 다른 결제로 넘기지 않는다. Plus의 5시간 한도는 앱끼리 함께 쓴다.
- 앱은 쓰고 있는 ChatGPT 계정을 설정이나 계정 메뉴에 보여야 한다.
- 출처: https://developers.openai.com/siwc/token-sharing-open-source 와 그 아래 sign-in, self-hosted-vms, profiles-and-sessions, models-and-inference, preview-limitations, errors-and-recovery

구독 없는 경로 (요청을 보내 확인):

- OpenRouter의 `openai/gpt-6.3-astra`는 Chat Completions에서 도구 호출과 결과를 되돌리는 두 턴이 된다. 지금 명세의 OpenAI 형식 어댑터로 된다.
- 추론 글 없이 표준 필드만 되돌렸다. 도구 호출 앞에 추론이 붙는 경우는 만들지 못해 확인하지 못했다. 둘째 턴에는 `reasoning_details`가 왔다.
- 작은 요청 네 번에 약 0.01달러다.
- 환경 변수 OPENAI_API_KEY로 OpenAI에 직접 보낸 요청은 401(invalid_api_key)이었다. 구독 경로는 고정 키가 아니라 로그인으로 받는 토큰이다.

## 닿는 것

- 10: 구독 경로는 OpenAI Responses 어댑터와 OAuth 로그인이 필요하다. "제3의 형식은 미리 만들지 않는다"를 그때 고친다.
- 10, 11: 역할마다 제공자 항목을 고르는 설정.
- 05: 자격 증명에 환경 변수와 credentials 파일 말고 갱신되는 토큰이 더해진다.
