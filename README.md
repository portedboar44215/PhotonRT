# PhotonRT
PhotonRT 是基于 Photon Main 1.3b（原作者 SixthSurge），使用生成式人工智能技术修改而来的 Minecraft 光追光影
## 加入的功能

- **体素光追全局光照（Shape-Aware Voxel GI）**：在阴影阶段体素化场景，追踪方块光、自发光体与天空/太阳间接光；支持非完整方块形状、时域累积、重投影与空间降噪，可在「光线追踪设置」中调整 `RT_QUALITY`（0–4）、采样数、步数、强度与昼夜系数。
- **逐面光照（Per-Face Light）**：按方块面的位置与法线计算光照/遮蔽，支持非完整方块与面级遮挡，避免整方块统一光照。
- **体素反射（Voxel Reflections）**：开启后，2区块范围内不透明表面在 SSR 基础上叠加体素反射。
- **FSR 1.0 上采样**：EASU 空间上采样 + 可调锐度（`FSR设置`：FSR 版本 / 分辨率 50%–100% / 锐度）。默认关闭，不需要额外模组。
- **其他调整**：
  - 移除原版屏幕空间环境光遮蔽（SSAO/GTAO）及对应选项，仅保留 Minecraft 原版环境光遮蔽（默认关闭）；
  - 简体中文与英文本地化。

## 已知问题

- FSR功能在部分设备上会导致性能下降
- 体素反射中部分方块纹理异常

## 安装方式

1. 准备 Minecraft Java（仅在26.3、26.4，Iris测试）。
2. 下载光影包 ZIP
3. 将 ZIP 放入 Minecraft 的 `shaderpacks` 目录。
4. 启动游戏，进入「选项 → 视频设置 → 光影包」，选择 PhotonRT，点击「应用」。
5. 打开光影包设置，在「配置文件」中选择预设（默认高）；需要时再进入「PhotonRT设置」调整 FSR、接触阴影或光线追踪选项。FSR 默认关闭，如需使用请在「FSR设置」中开启 FSR 1.0。


> 许可：本光影基于 SixthSurge 的 Photon Main 1.3b（见 `LICENSE`）；FSR 1.0 代码来自 AMD（见 `LICENSE_FSR1.txt`）
