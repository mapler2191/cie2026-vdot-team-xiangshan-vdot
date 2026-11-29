# 复现指南

从零到三项 a0 回归、波形和性能的最短路径。路径按 Ubuntu 虚拟机书写；把 `$HOME/risv` 换成你的目录。

## 1. 固定版本

| 组件 | 版本 |
|---|---|
| XiangShan | `16ae9ddcda54fc9a2fddffad73174cf793ac7814` |
| NEMU | `a48a11f208ff81ad765591d83271d1b339fb3861` |
| 配置 | `KunminghuV2MinimalConfig` |
| boot flash | 16 B，SHA256 `fea548655a8b6eecacace83e2f4380a18b8aa83bce964c8aae4cffbe2f5a9724` |

## 2. 环境变量

先进入参赛仓库根目录。下文的 `REPO` 指向这份仓库，`NEMU_HOME` 指向独立的 NEMU 构建目录。

```bash
export REPO="$(pwd -P)"
export JAVA_HOME=/opt/graalvm-jdk-21
export PATH=$JAVA_HOME/bin:/usr/local/llvm/bin:$PATH
export NOOP_HOME=$HOME/risv/xs-env/XiangShan
export NEMU_HOME=$HOME/risv/nemu-rebuild/NEMU
```

从比赛 VM 的已有仓库取出固定提交到新目录。若 NEMU_HOME 目录已存在，请选另一个空路径。

```bash
(
  set -e
  test ! -e "$NEMU_HOME"
  mkdir -p "$(dirname "$NEMU_HOME")"
  git clone --no-checkout "$HOME/risv/xs-env/NEMU" "$NEMU_HOME"
  git -C "$NEMU_HOME" checkout --detach a48a11f208ff81ad765591d83271d1b339fb3861
)
```

> `NOOP_HOME` 是否就是早期负位宽错误的唯一根因，我们没有做对照实验，只能说"设置后能过"。

## 3. 应用补丁

使用第 1 节所列提交的干净源码树。复用已有香山仿真器时，直接从 NEMU 步骤开始。香山 RTL 的首次集成步骤如下。

```bash
cd "$NOOP_HOME"
git apply "$REPO/rtl/xiangshan/xiangshan-vdot-complete.patch"
```

在干净的 NEMU 源码树中核对提交并应用完整补丁。

```bash
(
  set -e
  cd "$NEMU_HOME"
  test "$(git rev-parse HEAD)" = a48a11f208ff81ad765591d83271d1b339fb3861
  git apply --check "$REPO/nemu/nemu-final.patch"
  git apply "$REPO/nemu/nemu-final.patch"
)
```

`nemu-final.patch` 包含译码、点积运算及 M 模式下的异常处理。历史 `nemu-tval.patch` 是针对带诊断打印版本的增量修复，用于解释旧库与新库的差分对照。

## 4. 用交付配置重建 NEMU

复用比赛 VM 依赖时，在第 3 节的独立源码树中执行以下命令。这里仅拷贝 NEMU 的第三方依赖目录，SoftFloat 的目标文件和库在新目录重新构建。

```bash
python3 - "$HOME/risv/xs-env/NEMU" "$NEMU_HOME" <<'PY'
import shutil
import sys
from pathlib import Path

original, new = map(Path, sys.argv[1:])
for name in ("softfloat/repo", "nanopb", "LibCheckpoint", "gcpt_restore"):
    source = original / "resource" / name
    target = new / "resource" / name
    if source.is_dir() and not target.exists():
        exclude = [".git"]
        if name == "softfloat/repo":
            exclude.extend(["*.o", "*.a", "*.so", "*.d"])
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, target, ignore=shutil.ignore_patterns(*exclude))
PY
```

```bash
(
  set -e
  cd "$NEMU_HOME"
  cp "$REPO/nemu/nemu.config" configs/cie-vdot_defconfig
  make cie-vdot_defconfig
  make -j2
  sha256sum build/riscv64-nemu-interpreter-so
)
```

本次独立构建使用仓库中的完整 `nemu.config`。在新目录中应用补丁，复用比赛 VM 的依赖源码，重新生成配置、编译并链接参考库。SoftFloat 等依赖版本、配置及输入哈希见 [重建验证包](../nemu/rebuild-verification.zip) 的 `manifest.json`。仿真器与启动镜像沿用冻结文件。

## 5. 构建香山

```bash
cd $NOOP_HOME
make emu CONFIG=KunminghuV2MinimalConfig JVM_XMX=12G EMU_THREADS=2 -j2
sha256sum build/emu
sha256sum $NEMU_HOME/build/riscv64-nemu-interpreter-so
sha256sum $HOME/risv/artifacts/boot-minimal.bin
```

本次验证使用的冻结仿真器 SHA-256 以 `755c80de` 开头，flash 以 `fea54865` 开头。冻结交付库为 `740e9213…`，独立重建库为 `e680339f…`；两者的二进制哈希不同。第 7 节给出使用重建库的功能复现结果。

## 6. 编译软件

```bash
cd "$REPO/software"
make all hello vadd exception-check perf perf-reverse vdot-wave
make evidence          # 新增证据测试：mtval probe、三类基础测试、高位、背靠背
make a0-check          # 三支 a0 入口
```

## 7. 使用重建库验证三项 a0 回归与两类 mtval

以下示例将本次运行的日志写入新目录。`REF` 必须指向第 4 节刚生成的库。三项 a0 镜像来自本仓库的 `make a0-check`，两支异常检查镜像取自已归档的 A/B 用例。

```bash
(
  set -e
  EMU="$NOOP_HOME/build/emu"
  REF="$NEMU_HOME/build/riscv64-nemu-interpreter-so"
  FLASH="$HOME/risv/artifacts/boot-minimal.bin"
  AB="$REPO/results/t5-nemu-fixed-regressions"
  OUT=$(mktemp -d "$HOME/nemu-check.XXXXXX")
  echo "$OUT"
  sha256sum "$EMU" "$REF" "$FLASH" > "$OUT/inputs.sha256"
  for t in exception-check-a0 sew16-diff-test vl0-diff-test vadd-a0 vdot-a0; do
    case "$t" in
      *-a0) image="$REPO/software/build/$t.bin" ;;
      *)    image="$AB/$t.bin" ;;
    esac
    "$EMU" -i "$image" --diff "$REF" -F "$FLASH" > "$OUT/$t.log" 2>&1
    grep -F 'Difftest enabled' "$OUT/$t.log"
    grep -F 'HIT GOOD TRAP' "$OUT/$t.log"
    grep -F 'instrCnt' "$OUT/$t.log" | tail -1
  done
)
```

| 用例 | 核验内容 | 本次结果 |
|---|---|---|
| `vdot-a0` | 完整点积回归 | GOOD TRAP，退出码 0；841,260 条指令，790,553 周期 |
| `vadd-a0` | 标准向量加法回归 | GOOD TRAP，退出码 0；23,876 条指令，16,870 周期 |
| `exception-check-a0` | 三次 trap 的异常回归 | GOOD TRAP，退出码 0；274 条指令，2,865 周期 |
| `sew16-diff-test` | 程序核对 `mcause`、`mepc` 和 `mtval=0x0220a18b`，同步运行 difftest | GOOD TRAP，退出码 0 |
| `vl0-diff-test` | 程序核对 `mcause`、`mepc` 和 `mtval=0x0`，同步运行 difftest | GOOD TRAP，退出码 0 |

重建的三支 a0 镜像分别与 VM 原镜像 SHA-256 一致，运行计数与冻结日志一致。两支异常检查镜像的编译常量见 [归档构建脚本](../results/t5-nemu-fixed-regressions/build-ab-binaries.sh)，CSR 比较见 [检查源码](../software/mtval_check.S)。本次用新编译的参考库运行上述五项检查；八例探针的独立测量见第 10 节。

[验证包](../nemu/rebuild-verification.zip)含构建日志、五份原始仿真日志和 `manifest.json`，后者记录参考库、程序镜像的哈希及各次退出状态。

## 8. 历史三项回归（x0 trap 字）

```bash
for t in vdot vadd exception-check hello; do
  "$NOOP_HOME/build/emu" -i "$REPO/software/build/$t.bin" \
    --diff $NEMU_HOME/build/riscv64-nemu-interpreter-so \
    -F $HOME/risv/artifacts/boot-minimal.bin
done
```

数字与上面相同；hello 会打印 `hello xiangshan, I am <团队名>, IP address <VM IP>`。

## 9. 性能

```bash
"$NOOP_HOME/build/emu" -i "$REPO/software/build/perf.bin"         --diff $NEMU_HOME/build/riscv64-nemu-interpreter-so -F $HOME/risv/artifacts/boot-minimal.bin
"$NOOP_HOME/build/emu" -i "$REPO/software/build/perf-reverse.bin" --diff $NEMU_HOME/build/riscv64-nemu-interpreter-so -F $HOME/risv/artifacts/boot-minimal.bin
```

期望：

```text
PERF_ORDER baseline-first
PERF_V1 iterations=256 baseline_cycles=7881 custom_cycles=5141

PERF_ORDER custom-first
PERF_V1 iterations=256 baseline_cycles=7882 custom_cycles=5119
```

## 10. 8 种非法配置的 mtval

```bash
cd "$REPO/software"
make evidence
"$NOOP_HOME/build/emu" -i "$REPO/software/build/mtval-probe.bin" -F $HOME/risv/artifacts/boot-minimal.bin --no-diff
```

期望 8 行 `[RESULT n]`：VL=0/1/7/9 的 `mtval=0x0`；SEW=16/LMUL=2/vstart=1 的 `mtval=0x220a18b`；
标准非法 `0x7b`。结尾 `[PROBE] done traps=8`。这次是 `--no-diff`，测的是 DUT 本身。

## 11. 单元测试

```bash
cd "$REPO"
python3 tools/run_tests.py
```

期望 `PASS vectors=69656 checked=69657 cancelled=4 cycles=108440`。
需要 Icarus Verilog 14.0。仓库不包含 600 MB 的 OSS CAD Suite；把 OSS CAD Suite 解压到
`tools/oss-cad-suite`，或确保 `iverilog`/`vvp` 在 PATH 中。

## 12. 波形

```bash
cd "$REPO/software" && make vadd-wave
cd $NOOP_HOME
./build/emu-fst -i "$REPO/software/build/vadd-wave.bin" \
  --diff $NEMU_HOME/build/riscv64-nemu-interpreter-so \
  -F $HOME/risv/artifacts/boot-minimal.bin --dump-wave
```

`emu-fst` 需要在 `difftest/verilator.mk` 中开 `EMU_TRACE=fst` 独立构建，避免覆盖普通 `emu`。
vdot 同理（`make vdot-wave`）。离线分析：

```bash
cd "$REPO"
python3 tools/extract_vadd_wave.py && python3 tools/report_vadd_wave.py
python3 tools/extract_vdot_wave.py && python3 tools/report_vdot_wave.py
```

精简 VCD 在 `evidence/waves/*-focused.vcd` 与 `results/latency-comparison/*-focused.vcd`。

## 13. 常见问题

| 现象 | 处理 |
|---|---|
| 第 2 条指令 mismatch | 两边显式 `-F` 同一个 16 B flash |
| 异常 `mcause/mepc=0` | 确认 `CONFIG_NMIE_INIT=y`、`MDT_INIT` 关闭 |
| `mtval` 不一致 | 确认从指定基线应用了 `nemu-final.patch`；vdot 的 VL 类应为 0，SEW/LMUL/vstart 类应为指令字 |
| `NoSuchElementException: NOOP_HOME` | 显式 `export NOOP_HOME` |
| FST 构建失败 / VM 关机 | 保留生成 RTL/C++，用 `OPT_FAST=-O0`、单任务续编 |
| 日志交错 | 以完整行 `GOOD TRAP`、`PERF_V1` 为准 |
