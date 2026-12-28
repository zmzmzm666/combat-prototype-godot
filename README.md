# 战斗向微型原型 v0.1（Godot）

第三人称 3D 近战 Boss 战原型，用来验证「读招应对 → 攒印记 → 破防技 → 输出窗口」的核心循环。

- Godot 4.8.stable，GL Compatibility
- 设计依据：../design-draft.md
- 数值：data/*.json，说明见 docs/配置表说明.md
- 素材许可：docs/素材许可.md

## 操作

| 动作 | 键鼠 | 手柄 |
| --- | --- | --- |
| 移动 | WASD | 左摇杆 |
| 轻攻击 | 鼠标左键 | RB |
| 防御 | 鼠标右键 | LB |
| 闪避 / 疾奔 | 空格 | B |
| 破防技 | F | Y |
| 喝药 | R | X |
| 开始 / 重新开始 | Enter 或空格 | A |
| 静音 | M | — |

## 导出网页

    godot --headless --path . --export-release "Web" export/web/index.html

仓库里带有与爬塔原型相同的 GitHub Pages 工作流，但本仓库没有推送，也没有发布。

## 验证

    godot --headless --path . --script res://scripts/tools/verify_loop.gd
    xvfb-run -a godot --path . --resolution 1280x720 --script res://scripts/tools/capture_shots.gd
