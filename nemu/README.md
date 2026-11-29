# NEMU 参考模型

| 文件 | 说明 |
|---|---|
| [nemu-final.patch](nemu-final.patch) | 从 NEMU 基线 `a48a11f` 重建的完整补丁 |
| `nemu-tval.patch` | 已有调试版本上的 mtval 增量修复，用于历史 A/B 对照 |
| `nemu-vdot-validated.patch` | 跑出归档日志的版本，含诊断 `fprintf` |
| `nemu-vdot-clean.patch` | 早期精简打印的扩展，未包含 mtval 分阶段修复 |
| `nemu.config` | 独立重建时使用的完整 Kconfig 配置 |

## 应用

在固定的干净基线上应用 [nemu-final.patch](nemu-final.patch)，并加载本目录的 `nemu.config`。[复现指南第 3 至 7 节](../docs/REPRODUCE.md)给出了构建和验证命令。

## 关键配置

```text
CONFIG_RVV=y
CONFIG_RV_SMRNMI=y
CONFIG_NMIE_INIT=y
# CONFIG_MDT_INIT is not set
CONFIG_TVAL_EX_II=y
```

## 已知边界

`vdot_illegal_no_tval` 是全局标志，只在 M 模式 `EX_II/EX_VI` 消费；S/VS 委托、RNMI、重新初始化路径未覆盖。详见 `docs/LIMITATIONS.md`。
