# DING 작업 체크리스트

## 0. 빌드/개발 환경
- [x] `ComposableArchitectureMacros` 매크로 로딩 실패 원인 확인
- [x] Xcode / Swift Package / DerivedData 정리 후 재빌드 확인
- [x] `DING/App/DINGApp.swift` 연쇄 빌드 오류 재확인
  - 메모: `-destination 'platform=iOS Simulator,name=iPhone 16'` 경로에서는 매크로 로딩 오류가 재현됐고,
    `-destination 'generic/platform=iOS Simulator'` 빌드는 정상 성공 확인

## 1. 앱 시작 / 인증 / 부트스트랩
- [x] `DING/App/AppReducer.swift`의 `bootstrap()` 실패 처리 추가
- [x] 저장된 세션이 만료되었을 때 fallback 또는 로그아웃 처리 추가
- [x] 부트스트랩 시 로컬 seed/서버 데이터 merge 정책 정리

## 2. 온보딩
- [x] `DING/Features/Onboarding/OnboardingFeature.swift`에서 실제 위치 권한 요청 연결
- [x] 위치 권한 허용/거부/제한 상태별 UI 및 흐름 분기 추가
- [x] 온보딩 완료 처리와 세션 상태 반영 검증

## 3. 홈
- [x] `DING/Features/Home/HomeFeature.swift`의 사용자명 하드코딩 제거
- [x] `See All` 동작 연결
- [x] dashboard 로딩 실패 처리 추가

## 4. 러닝 플로우
- [x] `DING/Features/Run/RunFeature.swift`의 `finishTapped` 에러 처리 추가
- [x] `viewDingResultsTapped` 에러 처리 추가
- [x] `confirmSendTapped` 에러 처리 추가
- [x] `Discard` 시 active run 정리 여부 명확화 및 수정
- [x] 요약 화면 사용자명 하드코딩 제거
- [x] 매치 후 채팅 생성/저장 흐름 개선
- [x] `RunLocationTracker` 자동 일시정지/복귀/권한 변화 시나리오 점검

## 5. DING / 매칭
- [x] `DING/Features/Ding/DingFeature.swift` 필터의 `preference` 반영
- [x] `DING/Core/Matching/DingMatchingEngine.swift` 하드코딩 규칙 정리
- [x] 거리/시간/선호도 필터 정책 일관화

## 6. 채팅
- [x] `DING/Features/Chat/ChatFeature.swift` 메시지 전송 후 상태 갱신 보강
- [x] `unreadCount`, timestamp 처리 개선
- [x] `DING/Core/Repositories/AppRepository.swift`의 `saveThreads` 전체 저장 정책 정리

## 7. 프로필
- [x] `DING/Features/Profile/ProfileFeature.swift` 저장 실패 처리 추가
- [x] 저장 중 중복 탭 방지 및 버튼 상태 개선
- [x] 저장 후 편집값 동기화 검증

## 8. 네트워크 / 저장소 / 환경설정
- [x] `DING/Core/Network/Endpoints.swift`의 `baseURL` 환경 분리
- [x] `DING/Core/Network/APIClient.swift` timeout / retry / offline 대응 검토
- [x] `DING/Core/Persistence/PersistenceClient.swift`의 `fatalError` 제거 또는 완화
- [x] `SessionStorage`, `SocialStorage` 키 상수화

## 9. Mock / 하드코딩 정리
- [x] `MockData` 의존 범위 축소 또는 debug 전용 분리
- [ ] 홈/러닝/매치/채팅의 하드코딩 텍스트 및 사용자 데이터 제거
- [ ] 실제 API 응답 기반으로 대체 가능한 부분 정리

## 우선순위 순서
1. 빌드 환경 복구
2. 앱 시작/인증/부트스트랩 에러 처리
3. 온보딩 위치 권한 연결
4. 홈/러닝 하드코딩 제거
5. DING 필터/매칭 정책 반영
6. 채팅/프로필 에러 처리 및 저장 개선
7. 네트워크/저장소 구조 정리
8. MockData 축소
