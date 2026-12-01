# HansolTS | Hardware Stress Test

서버 및 워크스테이션의 출고 전 하드웨어 안정성 검증을 위한 Linux 기반 CPU / NVIDIA GPU 스트레스 테스트 도구입니다. 연산 및 VRAM 샘플 검증, 고부하 전력 공급·냉각 상태 확인, CSV/LOG 자동 기록을 지원합니다.

| 항목 | 내용 |
| --- | --- |
| Version | 1.0.0 |
| Build No. | 2026.11.27.001 |
| Build Date | 2026-11-27 |
| 기준 OS | Ubuntu 24.04 LTS |
| CPU 엔진 | stress-ng / Python 3 / psutil |
| GPU 엔진 | Docker / PyTorch 2.11.0 / CUDA 12.8 |

## 1. 테스트 방식

### CPU Stress Test

- 프로세스가 사용 가능한 전체 논리 CPU에 stress-ng 작업자를 배치합니다.
- `all`: 정수, 부동소수점, 행렬, 수학 및 논리 연산 등 여러 CPU stressor 연산 방식을 순차 반복합니다.
- `matrixprod`: 행렬 곱셈 연산을 집중적으로 수행합니다.
- 지정 시간 및 목표 CPU 부하율에 따라 자동 진행하며 `--verify`로 지원되는 연산의 오류를 검증합니다.
- CPU 사용률, 온도, 패키지 소비전력(지원 센서 및 권한 필요), 클럭, RAM 사용량 및 Load Average를 수집합니다.
- CPU 자동 온도 차단은 지원하지 않습니다. 별도 온도 모니터링이 필요합니다.

### GPU Stress Test

- NVIDIA GPU마다 UUID를 기준으로 독립적인 작업 프로세스를 실행합니다.
- FP16 대형 행렬 곱셈(PyTorch CUDA)을 반복하여 GPU 연산 및 Tensor Core 활용 부하를 인가합니다.
- VRAM 용량과 가용 공간에 따라 행렬 크기를 자동 선택하고 추가 VRAM을 할당합니다.
- 64MiB 단위로 VRAM 데이터를 순환 반전하며 읽기·쓰기 부하를 인가합니다.
- 약 30초마다 및 종료 시 NaN/Inf 여부와 VRAM 데이터 샘플을 검증합니다.
- 현재 Power Limit에 목표 비율을 적용하여 목표 전력을 계산하고, 약 2초마다 전력과 코어 온도를 확인합니다. 최근 3개 전력 샘플 평균에 따라 연산 후 대기 시간을 자동 조절합니다.
- 목표 전력 허용 범위는 목표값 ± (현재 Power Limit / 60)입니다. 목표 도달은 GPU와 환경에 따라 달라집니다.
- GPU의 Power Limit 및 클럭 설정은 변경하지 않습니다. 설정한 GPU 코어 온도에 도달하면 오류로 중단합니다.
- 테스트 종료 시 반복 횟수, VRAM Sweep 횟수, 최고 샘플 온도 및 전력 통계를 기록합니다.

> 실제 LLM 학습을 실행하는 도구가 아니라 연산 기반 스트레스 테스트입니다. VRAM 샘플 검증은 전체 메모리 정밀 진단을 대체하지 않습니다.

## 2. 기본 테스트 설정

| 항목 | CPU | GPU |
| --- | --- | --- |
| 테스트 시간 | 1800초 (30분) | 1800초 (30분, 준비 시간 별도) |
| 기본 부하 | CPU 93% | 현재 Power Limit의 95% |
| 연산 방식 | all | FP16 행렬 곱셈 |
| 메모리 | RAM 사용량 모니터링 | VRAM 할당 목표 85% |
| 온도 보호 | 수동 모니터링 | GPU 코어 85°C 자동 중단 |
| 로그 | CSV + LOG | CSV + LOG |

## 3. 사전 설치 (Ubuntu 24.04 LTS)

이미 설치되어 정상 동작하는 항목은 생략합니다. 운영 장비에서는 드라이버 설치·재부팅 및 Docker 재시작 전에 서비스 영향을 확인합니다.

### 3-1. 공통 패키지 및 CPU 테스트 환경

```bash
sudo apt update
sudo apt install -y git curl ca-certificates gnupg stress-ng python3 python3-psutil lm-sensors htop
lscpu
sensors
stress-ng --version
/usr/bin/python3 -c 'import psutil; print(psutil.__version__)'
```

GPU 테스트만 필요할 경우 stress-ng와 psutil은 필수는 아닙니다.

### 3-2. NVIDIA 드라이버 (GPU 테스트용)

```bash
nvidia-smi
nvidia-smi -L
```

위 명령이 정상이라면 드라이버 재설치는 생략합니다. 미설치 상태라면 GPU 모델과 호환되는 드라이버를 확인한 후 설치합니다.

```bash
sudo apt install -y ubuntu-drivers-common linux-headers-$(uname -r)
ubuntu-drivers devices
sudo ubuntu-drivers install
sudo reboot
```

서버용 드라이버가 필요한 환경에서는 지원 모델을 확인하고 `sudo ubuntu-drivers install --gpgpu`를 대안으로 사용합니다. 재부팅 후 `nvidia-smi`로 확인합니다.

### 3-3. Docker Engine 설치 (GPU 테스트용)

기존 Docker가 정상 동작하면 생략합니다. 기존 docker.io/containerd 등과 충돌하는 패키지가 있다면 운영 환경을 확인한 후 처리합니다.

```bash
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources > /dev/null <<EOF_DOCKER
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF_DOCKER
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

로그아웃 후 다시 로그인(SSH 재접속)하여 확인합니다. docker 그룹은 root 수준의 권한을 부여하므로 신뢰된 관리자에게만 허용합니다.

```bash
docker run --rm hello-world
```

### 3-4. NVIDIA Container Toolkit 설치 (GPU 테스트용)

```bash
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt update
sudo apt install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

### 3-5. PyTorch 이미지 다운로드 및 CUDA 확인

```bash
export TORCH_IMAGE="pytorch/pytorch:2.11.0-cuda12.8-cudnn9-runtime"
docker pull "$TORCH_IMAGE"
docker run --rm --gpus all "$TORCH_IMAGE" nvidia-smi
docker run --rm --gpus all "$TORCH_IMAGE" python -c 'import torch; print(torch.__version__, torch.version.cuda); assert torch.cuda.is_available(); print([torch.cuda.get_device_name(i) for i in range(torch.cuda.device_count())])'
```

호스트에 CUDA Toolkit 또는 PyTorch를 별도로 설치할 필요는 없습니다. 호스트 NVIDIA 드라이버와 GPU가 컨테이너의 CUDA/PyTorch 버전을 지원해야 합니다. 이미지 태그는 현재 스크립트의 기본값이며, 필요한 경우 `TORCH_IMAGE` 환경 변수로 호환 이미지를 지정할 수 있습니다. MIG 환경은 지원 대상으로 검증되지 않았습니다.

## 4. GitHub 다운로드 및 실행 준비

신규 장비에서 다음 명령을 실행합니다.

```bash
cd ~
git clone https://github.com/leejyune/stress_test.git
cd ~/stress_test
chmod +x cpu-check/scripts/run-cpu-test.sh gpu-check/scripts/run-gpu-test.sh
```

### 기존 명령어 생성기와 호환되는 경로 설정 (권장)

기존 `~/cpu-check`, `~/gpu-check` 경로를 사용하는 명령어를 그대로 실행하기 위한 심볼릭 링크입니다. 아래 명령은 기존 파일이나 폴더가 없을 때만 링크를 생성합니다.

```bash
for d in cpu-check gpu-check; do
    if [ ! -e "$HOME/$d" ] && [ ! -L "$HOME/$d" ]; then
        ln -s "$HOME/stress_test/$d" "$HOME/$d"
    else
        echo "SKIP: $HOME/$d already exists; check existing scripts/logs"
    fi
done
ls -ld ~/cpu-check ~/gpu-check
```

기존 폴더가 있는 장비에서는 로그를 백업한 후 경로를 이전하거나, 아래 명령의 `~/cpu-check` 및 `~/gpu-check`를 각각 `~/stress_test/cpu-check`, `~/stress_test/gpu-check`로 바꾸어 실행합니다. 기존 폴더를 무조건 삭제하지 않습니다.

## 5. CPU 테스트 사용 방법

### 실행 형식

```bash
~/cpu-check/scripts/run-cpu-test.sh [테스트시간(초)] [연산방식] [CPU부하율(%)]
```

| 순서 | 파라미터 | 허용 값 | 기본값 |
| --- | --- | --- | --- |
| 1 | 테스트 시간 | 양의 정수(초) | 1800 |
| 2 | 연산 방식 | all / matrixprod | all |
| 3 | CPU 부하율 | 정수 1~100 | 93 |

```bash
# 기본 30분 / all / CPU 93%
~/cpu-check/scripts/run-cpu-test.sh

# 5분 간단 점검
~/cpu-check/scripts/run-cpu-test.sh 300 all 93

# 30분 / CPU 95% 고부하
~/cpu-check/scripts/run-cpu-test.sh 1800 all 95

# 30분 / 행렬 곱셈 집중 부하
~/cpu-check/scripts/run-cpu-test.sh 1800 matrixprod 93

# 1시간 / CPU 93%
~/cpu-check/scripts/run-cpu-test.sh 3600 all 93
```

소비전력 센서 접근 권한 문제로 Power가 `N/A`이면 관리자 권한으로 다시 실행해 확인할 수 있습니다. 센서·드라이버가 미지원이면 관리자 권한으로도 측정되지 않을 수 있습니다. sudo 실행 시 로그 소유권이 root가 될 수 있습니다.

```bash
sudo ~/cpu-check/scripts/run-cpu-test.sh 1800 all 93
```

CPU 부하율은 소비전력 비율이 아닙니다. 온도 센서가 정상인지 확인하고 별도 터미널에서 온도를 계속 확인합니다.

## 6. GPU 테스트 사용 방법

### 실행 형식

```bash
~/gpu-check/scripts/run-gpu-test.sh [테스트시간(초)] [목표전력(%)] [VRAM할당비율] [중단온도(°C)]
```

| 순서 | 파라미터 | 허용 값 | 기본값 |
| --- | --- | --- | --- |
| 1 | 테스트 시간 | 양의 정수(초) | 1800 |
| 2 | 목표 전력 | 20~98 (%) | 95 |
| 3 | VRAM 할당 비율 | 0.10~0.90 | 0.85 |
| 4 | GPU 코어 중단 온도 | 50~95 (°C) | 85 |

VRAM 비율은 소수로 입력합니다. 예: 0.90 = 90%. 실제 점유율은 CUDA 오버헤드, 기존 프로세스 및 가용 메모리에 따라 달라질 수 있습니다. 목표 전력은 GPU 사용률이 아니라 현재 Power Limit 대비 비율입니다.

```bash
# 기본 30분 / 전력 95% / VRAM 85% / 85°C 중단
~/gpu-check/scripts/run-gpu-test.sh

# 5분 간단 점검
~/gpu-check/scripts/run-gpu-test.sh 300 95 0.85 85

# 30분 표준 부하
~/gpu-check/scripts/run-gpu-test.sh 1800 95 0.85 85

# 30분 고부하 / 전력 98% / VRAM 90%
~/gpu-check/scripts/run-gpu-test.sh 1800 98 0.90 85

# 1시간 지속 부하
~/gpu-check/scripts/run-gpu-test.sh 3600 98 0.90 85
```

### GPU 목표 전력 예시

| 현재 Power Limit | 95% 목표 | 98% 목표 |
| ---: | ---: | ---: |
| 300W | 285W | 294W |
| 450W | 427.5W | 441W |
| 575W | 546.25W | 563.5W |
| 600W | 570W | 588W |

600W GPU에서 98%를 설정하면 목표 588W, 허용 범위 578~598W입니다. 실제 전력은 순간적으로 범위를 벗어날 수 있습니다. 온도 기준은 GPU 코어만 확인하며 VRAM Junction, Hotspot 및 냉각수 온도는 별도로 확인해야 합니다.

## 7. CPU + GPU 동시 부하 테스트

개별 테스트를 통과한 장비에서 PSU 용량, 전원 공급, 냉각 및 센서 상태를 확인한 후 별도 터미널에서 각각 실행합니다.

### AI 실사용 발열 모사 (예시)

터미널 1 — CPU:

```bash
~/cpu-check/scripts/run-cpu-test.sh 1800 all 30
```

터미널 2 — GPU:

```bash
~/gpu-check/scripts/run-gpu-test.sh 1800 98 0.90 85
```

### 시스템 고부하 검수 (예시)

터미널 1 — CPU:

```bash
~/cpu-check/scripts/run-cpu-test.sh 1800 all 95
```

터미널 2 — GPU:

```bash
~/gpu-check/scripts/run-gpu-test.sh 1800 98 0.90 85
```

실제 LLM 워크로드를 재현하는 것은 아닙니다. CPU 자동 온도 차단 기능이 없으므로 무인 실행하지 말고 CPU, GPU 및 수냉 시스템의 냉각수 온도를 확인합니다. 장비별 허용 온도는 제조사 사양 및 내부 검수 기준을 적용합니다.

## 8. 모니터링 및 중단

별도 터미널에서 필요한 명령을 실행합니다.

```bash
htop
watch -n 1 sensors
watch -n 1 nvidia-smi
```

GPU 시각화 도구가 필요한 경우:

```bash
sudo apt install -y nvtop
nvtop
```

테스트를 수동 중단하려면 실행 터미널에서 `Ctrl+C`를 누릅니다. GPU 테스트가 비정상 종료되어 컨테이너가 남은 경우, 실행 중인 검수 작업이 없는지 확인한 뒤 아래 명령을 사용합니다.

```bash
docker ps -a --filter name=rtxpro6000-stress
docker stop -t 2 rtxpro6000-stress
```

현재 버전의 GPU 컨테이너 이름은 GPU 모델과 무관하게 `rtxpro6000-stress`로 고정되어 있습니다. 같은 호스트에서 GPU 테스트 스크립트를 중복 실행하지 않습니다.

## 9. 로그 저장 및 판정

로그 폴더는 최초 실행 시 자동 생성됩니다. 모니터링 CSV는 약 1초 간격으로 기록됩니다.

```text
stress_test/
├── README.md
├── .gitignore
├── cpu-check/
│   ├── scripts/run-cpu-test.sh
│   └── logs/
│       ├── cpu_monitor_YYYYMMDD_HHMMSS.csv
│       └── cpu_stress_YYYYMMDD_HHMMSS.log
└── gpu-check/
    ├── scripts/
    │   ├── run-gpu-test.sh
    │   └── gpu_auto_stress.py
    └── logs/
        ├── gpu_monitor_YYYYMMDD_HHMMSS.csv
        └── gpu_stress_YYYYMMDD_HHMMSS.log
```

| 로그 | 기록 내용 |
| --- | --- |
| CPU monitor CSV | CPU 사용률, 최고 온도 및 센서별 온도, 패키지 전력, 평균/최소/최대 클럭, RAM, Load Average |
| CPU stress LOG | 약 10초 간격 상태, stress-ng 진행 및 결과, 종료 코드, 빌드 정보 |
| GPU monitor CSV | GPU별 UUID, 온도, 전력, Power Limit, GPU/Memory 사용률, VRAM 사용량, 클럭, P-state, 팬 속도 |
| GPU stress LOG | 약 2초 간격 전력 및 온도, duty, VRAM Sweep, 약 30초 간격 검증, 최종 통계 및 종료 코드 |

### CPU 정상 완료 예시

```text
stress-ng: info: passed: ...
stress-ng: info: failed: 0
CPU stress completed OK
Test exit code: 0
```

### GPU 정상 완료 예시

```text
Compute / VRAM sample validation OK
Average power target: ACHIEVED
GPU stress completed OK
ALL GPU STRESS TESTS COMPLETED OK
Test exit code: 0
```

**종료 코드 0만으로 최종 출고 합격을 판정하지 않습니다.** GPU는 전력 목표 미달 또는 VRAM Sweep 0회 경고가 있어도 정상 종료할 수 있습니다. 전력 목표 달성 여부, 온도 추세, 클럭 유지, VRAM Sweep 및 오류 여부를 LOG와 CSV에서 함께 확인합니다. GPU 전력 최종 통계는 30초 이후 샘플이 있으면 해당 샘플을 사용합니다. CPU 및 GPU 모두 센서 누락 또는 `N/A` 값을 확인합니다. GPU 컨테이너 내부 LOG 시간대는 호스트 시간대와 다를 수 있습니다.

## 10. 스크립트 업데이트

테스트가 모두 종료된 후 업데이트합니다.

```bash
cd ~/stress_test
git pull --ff-only
chmod +x cpu-check/scripts/run-cpu-test.sh gpu-check/scripts/run-gpu-test.sh
git log -1 --oneline
```

로컬에서 스크립트를 수정한 경우에는 먼저 변경 사항을 백업하고 `git status`로 확인합니다. 검수 재현을 위해 사용한 Git 커밋과 스크립트의 Version / Build No.를 기록합니다.

## 11. 로그 및 보안 관리

저장소의 `.gitignore`에 아래 내용을 추가하여 로컬 테스트 로그의 실수로 인한 Git 추가를 방지합니다.

```gitignore
**/logs/
*.csv
*.log
__pycache__/
*.pyc
```

이미 추적된 파일에는 `.gitignore`가 소급 적용되지 않으며, GitHub 웹에서 수동 업로드할 때도 로그를 제외해야 합니다. 고객사 정보, IP, 인증정보, 테스트 결과 등 외부 공개가 허용되지 않은 데이터는 Public 저장소에 올리지 않습니다.

## 12. 참고 문서

- [stress-ng](https://github.com/ColinIanKing/stress-ng)
- [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/)
- [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html)
- [PyTorch](https://pytorch.org/)

---

HansolTS | Hardware Stress Test — Version 1.0.0 / Build 2026.11.27.001
