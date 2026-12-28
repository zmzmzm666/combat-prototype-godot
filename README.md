# 战斗向微型原型 v0.6（Godot）

当前版本：**v0.6**（按住防御保持举盾姿势；精防后快刀后续清楚挥出；慢刀落刀与到达对齐且命中后不再前冲。数值未改）。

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

## 版本

- v0.6：按住防御改为持续举盾姿势（Idle_Shield），不再一下一下地格挡；精防后的 hitstop 不再把后续快刀卡在上一刀末势，后续每刀会抬剑再挥到接触；慢刀下劈接触对齐到达攻击距离的时刻，并去掉会拖住落刀的混合，命中后停止前冲。玩法数值未改。
- v0.5：修精准防御后 Boss 站桩仍出伤（连招中不再用受击动作掐掉后续挥砍）；慢刀前摇改为抬手→过顶停顿→下劈，反应窗口用颜色脉冲区分；地面距离提示改为以 Boss 为圆心的近/远环；闪避加短输入缓冲和小冷却对照条。数值未改。
- v0.4：修前闪结束后站直、侧移时剑不发白发虚，挥砍改播 swing。
- v0.3：接入 Mesh2Motion（CC0）动作并重定向到现有骨架。锁定 Boss 时，玩家和 Boss 的横移、后退改用对应方向动作；闪避改为前后左右侧跳，不再用翻滚。喝药改为能看出举杯的动作，破防技改为持剑突进。Boss 慢刀改为过顶蓄势后下劈，蓄力改为明显的蓄力姿势，后撤改为面向玩家后退，输出窗口改为跪地虚弱。角色换成 Quaternius Modular Character Outfits 的 Ranger 服装（CC0），Boss 体型更大。HUD 改为 Boss 血条和打断条在上方居中，玩家生命、精力、药水和印记在左下角，状态条变细，操作提示移到右下角。玩法规则、数值和按键未改。
- v0.2：换写实比例角色与动作库，补打击感反馈，调整越肩镜头。
- v0.1：第三人称 Boss 战核心循环。
