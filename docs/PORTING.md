# 板卡移植说明

## 目标边界

这个工具依赖 Qualcomm 厂商运行时读取 NPU 数据，不能仅靠 Ubuntu 通用包在任意 ARM 板卡上模拟出 NPU 指标。板卡至少要具备：

| 能力 | 作用 |
| --- | --- |
| CDSP FastRPC 传输库 | 提供 remote_handle64_*、rpcmem_* |
| FastRPC 设备节点 | 建立 AP 到 CDSP 的会话 |
| sysmon query skeleton | 返回 Q6/HVX/HMX/clock 数据 |
| 可访问的 /dev 权限 | 允许当前用户或 root 打开 FastRPC 节点 |

QCS8550/Kalama 的已验证组合是 Ubuntu 22.04、aarch64、libcdsprpc.so 和 /dev/adsprpc-smd。

## 迁移到另一块板

1. 在板卡上确认实际传输库：

~~~bash
ldconfig -p | grep -E 'lib(cd|ad)sprpc|libcdsprpc' || true
nm -D /path/to/libcdsprpc.so | grep -E 'remote_handle64_open|rpcmem_alloc'
~~~

2. 如果库不在标准路径，指定：

~~~bash
FASTRPC_LIBRARY=/vendor/lib64/libcdsprpc.so ./scripts/install.sh
~~~

3. 记录实际 FastRPC 节点。补丁默认尝试：

~~~text
/dev/fastrpc-cdsp
/dev/adsprpc-smd
~~~

如果板卡使用不同名称，需要在 patches/libqcnpuperf-ubuntu.patch 的 qcom_dsp_arch.c 部分增加回退路径，然后在该板卡上重新编译验证。

4. 运行两个独立验证：

~~~bash
qcnpuperf_cli
sudo nvtop
~~~

前者验证库和 FastRPC/sysmon 链路，后者验证 nvtop 适配层和界面。

## 不同 SoC 的注意点

- CDSP 域号必须与 FastRPC 运行时一致；当前 DSP_NPU0 使用 Qualcomm 的 CDSP 域号 3。
- FASTRPC_IOCTL_GET_DSP_INFO 只用于读取 Hexagon 架构名称。某些厂商内核不支持该 ioctl 时，nvtop 仍会显示 Qualcomm Hexagon NPU，但不会显示具体 vXX。
- Q6 利用率可能由多个 DSP 核心或厂商定义的有效时钟计算，因此少数平台可能短暂超过 100%；这不是界面层自动截断的问题。
- RAM 是共享主机内存，nvtop 显示的是 /proc/meminfo 的主机 used/total，不是独立 NPU VRAM。
- 没有 qprof 不影响本方案。

## 提交板卡支持

为新板卡提交支持时，至少应附上：

- SoC、Linux 版本、架构；
- FastRPC 传输库路径和 nm -D 关键符号；
- FastRPC 设备节点名称；
- qcnpuperf_cli 连续刷新输出；
- sudo nvtop 的设备标题和曲线截图或终端记录；
- 是否需要新增补丁。

不要把厂商 .so、DSP 固件、模型或 root 文件系统打包进仓库。
