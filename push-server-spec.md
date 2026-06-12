# DING Push / Match Flow Server Spec

## 목표
- 한 명만 러닝 종료해도 함께 달린 상대에게 DING 전송 가능
- 상대가 아직 종료하지 않았더라도 pending 상태로 저장
- 상대가 나중에 종료 후 상호 호감이면 match 생성
- DING 수신 시 상대에게 푸시 발송

## 핵심 정책
1. 후보 조회는 `내가 종료했는지`만 기준으로 가능
2. 상대가 종료하지 않았더라도 encounter candidate로 노출 가능
3. 한쪽만 보낸 상태는 `pending`
4. 양쪽 모두 보낸 상태만 `matched`
5. `sendDings` 응답에서 상호 호감이 아닐 경우 match를 내려주지 않음

## 권장 DB

### user_devices
- id
- user_id
- platform (`ios`)
- device_token
- push_enabled
- environment (`sandbox` / `production`)
- created_at
- updated_at
- last_seen_at

### encounters
- id
- run_id
- user_id
- other_user_id
- encounter_minutes
- distance_apart_km
- latitude
- longitude
- created_at

### ding_requests
- id
- encounter_id
- from_user_id
- to_user_id
- status (`pending`, `matched`, `cancelled`, `expired`)
- created_at
- updated_at

### matches
- id
- user_a_id
- user_b_id
- created_at

### notifications
- id
- user_id
- type (`ding_received`, `match_success`)
- title
- body
- payload_json
- read_at
- created_at

## API 초안

### 1. device token 등록
POST `/devices/register`

```json
{
  "platform": "ios",
  "deviceToken": "apns_token",
  "pushEnabled": true,
  "environment": "sandbox"
}
```

### 2. DING 후보 조회
GET `/ding/summary`

```json
{
  "encounters": 2,
  "sentCount": 1,
  "matchCount": 0,
  "topLocations": 1,
  "received": [],
  "candidates": [
    {
      "id": "encounter_uuid",
      "runner": {
        "id": "user_b_uuid",
        "displayName": "dubu"
      },
      "place": "Han River",
      "averagePace": "5'10/km",
      "encounterMinutes": 8,
      "distanceApartKM": 0.1,
      "likedYou": false,
      "runnerRunStatus": "running"
    }
  ],
  "matches": []
}
```

- `runnerRunStatus`: `running` | `finished`
- 상대가 아직 종료하지 않았어도 candidate 포함

### 3. DING 보내기
POST `/dings/send`

```json
{
  "encounterIDs": ["encounter_uuid"]
}
```

#### 응답 - 아직 상호 호감 아님
```json
{
  "match": null,
  "sent": [
    {
      "encounterId": "encounter_uuid",
      "status": "pending"
    }
  ]
}
```

#### 응답 - 상호 호감으로 즉시 매칭
```json
{
  "match": {
    "id": "match_uuid",
    "runner": {
      "id": "user_b_uuid",
      "displayName": "dubu"
    },
    "matchedAt": "2026-06-12T15:00:00Z",
    "conversationUnlocked": true
  },
  "sent": [
    {
      "encounterId": "encounter_uuid",
      "status": "matched"
    }
  ]
}
```

## 서버 로직

### 후보 조회
- 내 run 완료 여부만 검사
- encounter 데이터가 있으면 상대 run 종료 여부와 무관하게 candidate 포함
- `likedYou`는 상대가 이미 나에게 ding request를 보냈는지 기준

### DING 전송
각 encounterID에 대해:
1. encounter 유효성 검사
2. from_user != to_user 검사
3. 기존 내가 보낸 요청 있으면 중복 생성 방지
4. `ding_requests(from=A,to=B)` 생성
5. 반대 요청 `ding_requests(from=B,to=A)` 존재 여부 확인
6. 있으면
   - 둘 다 `matched`
   - `matches` 생성
   - 양쪽에 `match_success` 푸시
7. 없으면
   - `pending`
   - 수신자에게 `ding_received` 푸시

## 푸시 payload

### DING 수신
```json
{
  "aps": {
    "alert": {
      "title": "새 DING 도착",
      "body": "누군가 회원님에게 호감을 보냈어요. 러닝 종료 후 확인해보세요."
    },
    "sound": "default",
    "badge": 1
  },
  "type": "ding_received",
  "encounterId": "encounter_uuid",
  "fromUserId": "user_a_uuid"
}
```

### 매칭 성공
```json
{
  "aps": {
    "alert": {
      "title": "매칭 성사!",
      "body": "서로 DING을 보냈어요. 지금 대화를 시작해보세요."
    },
    "sound": "default",
    "badge": 1
  },
  "type": "match_success",
  "matchId": "match_uuid"
}
```

## 앱 쪽 후속 작업
- APNs token을 `/devices/register`로 업로드
- 푸시 payload `type` 기준으로 라우팅
- `ding_received` → 오늘의 DING
- `match_success` → 매칭/채팅 화면
