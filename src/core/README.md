# 整核 RTL

整核设计从 `core.f` 开始，顶层为 `or_core_top`，入口文件在 `top/`。该清单依次加载公共类型、后端、前端、Cache、MMU 和整核互连。Cache 模块由子清单 `cache/cache.f` 列出，供整核和 Cache 验证共用。

## Package 归属

| 目录 | 定义 |
|---|---|
| `pkg/` | 整核共享定义。`fe_be_interface_pkg.sv` 定义 FE–BE 交付的类型，`or_pmp_pkg.sv` 和 `or_pma_pkg.sv` 定义访存保护及属性配置。 |
| `fe/pkg/` | FE 自己维护的流水和取指类型。 |
| `be/pkg/` | BE 自己维护的配置、执行编码、内部类型及其类型检验。 |
| `cache/pkg/` | Cache 的参数和 schema，包含 Cache 内部载荷以及现用的 BE–Cache 端口类型。 |

新增定义由维护该契约的模块管理。跨模块共享的新增契约放在 `pkg/`，既有 BE–Cache 类型沿用各自的定义来源。`top/` 放整核顶层和互连模块，`core.f` 负责按依赖顺序编译 package。

## 构建与验证

在 cad1 的包根目录执行以下命令检查整核。

```bash
verilator --lint-only -DSYNTHESIS -Wno-fatal --top-module or_core_top -F src/core/core.f
```

`scripts/build.sh` 构建默认整核 COSIM 测试平台 `be_tb_top`。设计清单为本目录的 `core.f`。构建和运行命令见[包根目录说明](../../README.md)。

`sleep` 允许 SoC 门控核时钟。BE 等待 WFI 且 FE、DCache、NoC、MMU 分别报告空闲后，整核才置位。DCache 负责内部流水、队列、SRAM 写入和清扫，以及尚未与设备成交的 IO 写。已存放的脏行可以随核保留。NoC 独立跟踪已接手的传输。

DCache 回填接口只接收有效的缓存行数据。共享 NoC 的错误位仍用于取指和页表读取。
