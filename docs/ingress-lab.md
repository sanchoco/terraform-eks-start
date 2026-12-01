# Ingress 설계 검토 기록

공통 NodePort 뒤에서 앱을 선택하는 방식을 비교한 후 라우팅 API를 Gateway API로 변경했다. 현재 작업 순서와 검증 기준은 [Gateway API 실습 가이드](gateway-api-lab.md)에 있다. [Ingress 검토 당시의 결정](../histories/2026-12-01-gateway-api.md#내부-ingress-프록시로-공개-경로-확정)
