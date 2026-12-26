# 光学文件

打开「工具 → 专业工具 → 光学文件」。Zemax 选顺序模式 `.zmx`，CODE V 选镜头文本 `.seq`。文件上限为 8 MiB，支持 UTF-8 和带字节序标记的 UTF-16。应用只在本机读取处方，不执行宏、外部引用、优化或变焦求解。

## 查看和选面

- 默认从第一片玻璃开始等比例绘制。点「镜组」查看全范围，再点「全范围」回到镜组。相距很远的物面会缩小镜片在全范围图中的占比。
- 在图上点曲面或光阑端点，下方面表会滚动到该面。也可以点表格内任意一行，在图上查看该面的通光边缘。再次点选可取消。
- 双指捏合或双击局部放大，单指拖动已放大的截面。右上角的放大镜可单手操作，放大后点同一位置复位。
- 点「光线」可切换全部视场、单个视场或隐藏光线。颜色区分视场。开启系统「不依靠颜色来区分」时，多视场还会使用不同线型。
- 如果条件不足，点「查看读取说明」核对受影响的面和原因。无需下载玻璃库或 AI 模型。

「镜组」与「全范围」共用同一块按钮空间。隐藏光线后，光线入口仍留在原处。字号较大或屏幕较窄时，按钮会整体移到标题下方。

## 阅读 Lens Data

| 分组 | 用来核对什么 |
|---|---|
| 处方 | 曲率半径、厚度或到下一面的间距、面后材料 |
| 口径 | Zemax 的原始半口径、显式圆孔半径和机械半径，或 CODE V 的通光半径和机械半径 |
| 面型 | 面型名称、圆锥系数和备注 |

点「处方」「口径」「面型」或左右拖动滑块，松手后切换分组。切换时保留选中面。面号、表头、数字、材料和备注在各自的等宽列内居中，物面、光阑和像面在面号下标注。常规竖屏滚动时表头留在上方。宽度不足时横滑面表，表头与各行一起移动。使用辅助字号时，通过「显示列」菜单选择分组。

点选截面或表格中的面，再点面表右上角的「S… 详情」，即可查看和拷贝解析后的完整数值，包含有数据的偶次非球面系数。没有选面时，信息按钮显示文件名、面数、光阑和文件声明的主波长等信息。

表内的紧凑数值按可用列宽舍入，极小或极大的数值采用科学记数法。舍入只影响显示。面详情保留解析后的浮点精度，曲率转成半径后可能与源文件中的写法不同。∞ 表示平面半径或无穷远距离。

## 如何核对口径

所有口径列均为半径，使用文件声明的长度单位。全口径等于半径的两倍。没有明示的值以「—」表示。

| 项目 | Zemax | CODE V | 图中的位置 |
|---|---|---|---|
| 原始半口径 | DIAM | 见通光半径 | 处方保存的名义范围，可能由软件自动计算 |
| 圆形通光限制 | CLAP、FLAP | CIR、CIG 的通光项 | 选中曲面的两个端点。ZMX 缺少显式圆孔时，绘制时参考可用的 DIAM，「圆孔半径」列仍显示「—」 |
| 机械半径 | MEMA | EDG | 玻璃的外缘，仅供确定实体边界，不能放大通光孔 |
| 光阑 | STOP | STO | 成对短线标出通光边界，独立空气光阑中央留空 |

每个面独立计算矢高。机械边缘超出曲面时以平肩相接，胶合界面共用同一条曲线。缺少机械尺寸时，采用连续玻璃组内已知的最大半径补齐外轮廓。面表仍保留缺失值。点开读取说明可核对互相矛盾的半径、缺失的口径或相交的轮廓。镜片外缘用于截面预览，不能作为制造尺寸。

## 光线计算的适用范围

1. 只追迹共轴透射系统的子午面，支持平面、球面、圆锥面及受支持的偶次非球面。每条线与实际曲面求交，按局部法线和斯涅尔定律折射。只显示完整到达像面的光线。遇到不透光区域会在可通光区内重新取样。
2. 支持角度、物高、近轴像高、实际像高四类 Y 视场。没有 Y 视场时尝试轴上光束。每个视场取中心及两侧样本，最多 12 个视场。非零 X 视场、带旋转的渐晕和离开子午面的情况会略过。CODE V 的独立上下渐晕系数尚未用于光线取样。
3. 对 ZMX 的 `RAIM 0 <模式>` 读取第二个参数。关闭瞄准且有可用的入瞳直径或 F 数时，以主波长的近轴入瞳为基准。开启近轴或实际瞄准时，按文件保存的光阑半径取样，计算穿过光阑指定高度的实际光线。不会重新优化光阑尺寸。
4. 采用主波长，有需要时回退到第一个波长或 d 线。内置六家厂商共 1,609 项玻璃色散数据。命中牌号、波段有效时按目录计算，牌号和文件 nd 明显不符时会提示。模型玻璃、缺少色散系数等情况优先使用文件 nd 和可用的阿贝数作近似。没有可信折射率时保留面表和可绘制的几何，不生成光线。
5. 光线预览最多处理 512 个面，面表最多 4,096 个面。反射、折返、偏心、倾斜、遮拦、非圆形光阑和不支持的复杂面型会限制几何或中止追迹。温度、气压、完整玻璃库版本、镀膜、偏振和多重结构等会影响与原始设计软件的比较。精密分析请用原软件核对。

## 参考项目与数据

Swift 源码独立实现，无需在手机上运行 Python。

- [Optiland 的 ZMX 读取器](https://github.com/optiland/optiland/blob/2c59d3838cf34b7822535d096a08b3d9e2d2eead/optiland/fileio/zemax/reader/parser.py#L512-L529)用于核对通光限制、视场和光线瞄准参数。[MIT 许可](https://github.com/optiland/optiland/blob/2c59d3838cf34b7822535d096a08b3d9e2d2eead/LICENSE)
- RayOptics 的 [ZMX 视场解析](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/src/rayoptics/zemax/zmxread.py#L610-L629)、[CODE V 孔径命令](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/src/rayoptics/codev/cmdproc.py#L466)和[镜片边缘几何](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/src/rayoptics/elem/elements.py#L526-L673)用于核对格式与轮廓。[BSD-3-Clause 许可](https://github.com/mjhoptics/ray-optics/blob/a3da58d6cd6312cca209e1840a91da09517fe60a/LICENSE)
- Ansys OpticStudio 文档提供[面绘制选项](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Draw_surface_properties.html)、[视场定义](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Field_Type.html)与[光线瞄准方式](https://ansyshelp.ansys.com/public/views/secured/zemax/v26103/en/opticstudio_user_guide/OpticStudio_Help/topics/Ray_Aiming.html)。
- [refractiveindex.info 数据库](https://github.com/polyanskiy/refractiveindex.info-database/tree/e6d15e364f70de1cad8a96a20f75689f2fba8b21/database/data/specs)的 CDGM、Hikari、Hoya、Ohara、Schott、Sumita 光学玻璃系数随应用离线提供。[CC0 1.0](https://github.com/polyanskiy/refractiveindex.info-database/blob/e6d15e364f70de1cad8a96a20f75689f2fba8b21/LICENSE)

## 复验

`swift test --filter 'Lens|OpticalGlass|OpticsDocument'` 覆盖各列含义、非球面矢高、平肩与胶合外缘、瞄准模式、折射互易性、同一物点、窄孔、波长单位与画布定位。模拟器使用独立生成的处方测试单视场、三视场、选择和缩放。发布包检查会拒绝随包夹带的 ZMX 或 SEQ 文件。

要重建离线资源，下载[固定版本源码包](https://codeload.github.com/polyanskiy/refractiveindex.info-database/tar.gz/e6d15e364f70de1cad8a96a20f75689f2fba8b21)，运行 `python3 scripts/extract-optical-glass.py 下载的压缩包路径`。日常构建直接使用仓库中的 `Core/OpticalGlass.txt`。
