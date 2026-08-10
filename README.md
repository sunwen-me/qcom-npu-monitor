# Qualcomm NPU Monitor

在 Qualcomm QCS8550/Kalama 等 Linux aarch64 板卡上安装 Qualcomm NPU 实时监控环境。

这个仓库不复制 Qualcomm 或 nvtop 的完整源码。安装脚本会下载固定 commit，应用仓库内的窄补丁，然后编译并安装：

- libqcnpuperf：通过 FastRPC/sysmon 读取 Q6、HVX、HMX 和 NPU clock。
- Qualcomm NPU 版本的 nvtop：在终端显示 Qualcomm Hexagon NPU、利用率、时钟、温度和内存。

## 快速安装

在目标板卡上用普通用户执行，不要用 sudo 启动整个脚本；脚本只在安装阶段调用 sudo：

~~~bash
git clone https://github.com/sunwen-me/qcom-npu-monitor.git
cd qcom-npu-monitor
./scripts/install.sh
~~~

安装完成后：

~~~bash
sudo nvtop
~~~

终端中应出现 [Qualcomm Hexagon NPU]，并看到 NPU/Q6、HVX、HMX 曲线、NPU clock、温度、RAM used/total，以及进程 CPU 列。

官方库样例也会安装到 /usr/local/bin/qcnpuperf_cli。它是 ncurses 程序，适合直接在 SSH 终端验证 FastRPC 数据链路：

~~~bash
qcnpuperf_cli
~~~

## 安装选项

所有选项都通过环境变量传入：

~~~bash
PREFIX=/usr/local \
WORKDIR=$HOME/.cache/qcom-npu-monitor \
BUILD_JOBS=4 \
./scripts/install.sh
~~~

- PREFIX：安装前缀，默认 /usr/local。
- WORKDIR：源码和构建目录，默认 XDG_CACHE_HOME/qcom-npu-monitor 或 HOME/.cache/qcom-npu-monitor。
- BUILD_JOBS：并行编译数，默认 CPU 线程数。
- SKIP_APT=1：跳过 apt 依赖安装，适用于已经准备好工具链的系统。
- FASTRPC_LIBRARY=/path/to/libcdsprpc.so：手动指定厂商 FastRPC 传输库。

如果使用用户目录作为 PREFIX，启动时需要把 PREFIX/bin 加入 PATH，并设置 LD_LIBRARY_PATH=PREFIX/lib。

## 板卡要求

安装器面向 Debian/Ubuntu aarch64，要求目标板卡已有 Qualcomm DSP/NPU 运行时：

- libcdsprpc.so，并且导出 remote_handle64_*、rpcmem_* 等用户态 FastRPC 符号。
- FastRPC 设备节点通常是 /dev/fastrpc-cdsp 或厂商 Android 风格的 /dev/adsprpc-smd。
- DSP 侧提供 sysmon query skeleton；本工具不安装或替换厂商 DSP 固件。

libfastrpc_std.so 是 FastRPC 的标准辅助库，不等价于 CDSP RPC 传输库。只有它而没有 libcdsprpc.so 时，脚本会停止并提示手动指定兼容的传输库。

不需要安装 qprof。本项目直接调用 libqcnpuperf 的公开 API。

## 为什么有补丁

补丁都针对固定 commit，安装时通过 git apply 应用，便于审阅和更新：

- patches/libqcnpuperf-ubuntu.patch
  - 使用 FastRPC 源码中的用户态 fastrpc_ioctl.h，避免 Ubuntu 内核 UAPI 头版本过旧。
  - 将 CDSP 域号传给 FASTRPC_IOCTL_GET_DSP_INFO。
  - 在 /dev/fastrpc-cdsp 不存在时回退到 /dev/adsprpc-smd。
  - 将 Android/bionic 专用的 strlcpy/strlcat 替换为有界 snprintf。
  - 修正安装后的 qcnpuperf.pc，使用绝对 include/lib 路径。
- patches/nvtop-qualcomm-fallback-name.patch
  - 当当前内核不能返回 Hexagon ARCH_VER 时，仍显示 Qualcomm Hexagon NPU，避免被误认为只有 Adreno GPU。

当前 Qualcomm NPU 支持来自 Srinivas-Kandagatla/nvtop 的 Qualcomm 提交；upstream Syllo/nvtop 在本版本固定时没有该源文件。

## 验证和故障定位

先运行：

~~~bash
./scripts/verify.sh
sudo nvtop
~~~

常见问题：

1. libcdsprpc.so not found

   这是厂商运行时没有安装或库路径不在动态链接器搜索路径。使用 ldconfig -p | grep cdsprpc 检查，或设置 FASTRPC_LIBRARY。

2. 编译时报 remote.h、AEEStdErr.h 或 rpcmem.h 缺失

   安装器会自动下载并固定 FastRPC 头文件，不会覆盖 /usr/include 或厂商 .so。

3. qcom_dsp_open failed

   说明用户态库已经编译，但 FastRPC 到 CDSP 的运行时会话没有建立。检查设备节点权限、厂商 FastRPC 服务和 DSP skeleton；重新编译 nvtop 不能解决这类运行时问题。

4. 能看到标题但数值不刷新

   重点检查 sysmon query skeleton、CDSP 状态和板卡厂商的 FastRPC 配置。运行 qcnpuperf_cli 可以把问题从 nvtop 界面层隔离出来。

详细的板卡移植说明见 docs/PORTING.md。

## 更新固定版本

修改 versions.env 后，先在一块已知可用板卡上运行：

~~~bash
SKIP_APT=1 WORKDIR=$HOME/.cache/qcom-npu-monitor-test ./scripts/install.sh
~~~

确认 qcnpuperf_cli 和 sudo nvtop 都能刷新，再提交版本变更和对应补丁。

## 许可证

本仓库的脚本和文档采用 MIT 许可证。下载的第三方项目仍受其各自许可证约束；构建产物不会提交到本仓库。
