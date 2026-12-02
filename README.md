# HansolTS | Hardware Stress Test

Version 1.0.0 | Build 2026.11.27.001 | 2026-11-27

서버 및 워크스테이션의 CPU/GPU 연산 안정성 및 고부하 냉각 성능 검증 도구입니다.

## 테스트 방식

- **CPU:** stress-ng 기반 전체 논리 CPU 부하 및 연산 검증 (`all`, `matrixprod`).
- **GPU:** PyTorch/CUDA 기반 FP16 행렬 곱셈, VRAM 읽기·쓰기 및 샘플 검증. GPU별 목표 소비전력에 맞춰 부하를 자동 조절하며 기존 Power Limit은 변경하지 않습니다.
- 테스트 진행 결과 및 모니터링 데이터를 LOG/CSV로 자동 저장합니다.

## 필요 소프트웨어

- Ubuntu 24.04 LTS (권장), Git
- CPU: stress-ng, Python 3, psutil
- GPU: NVIDIA Driver, Docker, NVIDIA Container Toolkit, PyTorch CUDA Docker Image

## 사용 방법

`~/stress_test`에 다운로드한 경우 기준입니다.

### CPU Stress Test

```bash
bash ~/stress_test/cpu-check/scripts/run-cpu-test.sh 1800 all 95
```

인자 순서: 테스트 시간(초) / 연산 방식(all 또는 matrixprod) / CPU 부하율(%)

### GPU Stress Test

```bash
bash ~/stress_test/gpu-check/scripts/run-gpu-test.sh 1800 98 0.90 85
```

인자 순서: 테스트 시간(초) / 목표 전력(Power Limit 대비 %) / VRAM 할당 비율 / 중단 온도(°C)

### 참고

CPU는 자동 온도 중단 기능이 없으므로 별도 모니터링이 필요합니다. GPU는 설정 온도 도달 시 중단됩니다. 로그는 각 테스트의 `logs/` 폴더에 저장됩니다.
