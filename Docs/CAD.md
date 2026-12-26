# 3D 文件的本机组件与重建

**iToolbox 使用 Open CASCADE Technology 处理 STEP 和 IGES 几何数据。** 在「工具 → 专业工具 → 3D 文件」中选择模型。SwiftUI 管理文件、状态、零件选择和视角控制，本机 WebKit 视图使用 Three.js 显示网格。查看模型无需连接在线转换服务。存放在云盘的原件可能需要先下载。

## 旋转与选择

1. 单指在模型区域向任意方向拖动。拖过顶点后可以继续旋转，左下角的 XYZ 坐标轴随视角变化。在 iOS 26 上，模型区域的水平拖动优先于整页右滑返回。仍可使用屏幕边缘返回。
2. 双指捏合缩放、同向移动平移、绕两指中点扭转。这三个动作可以组合。用视角菜单切换正、后、左、右、俯、仰视图。点复位回到默认视角。
3. 打开「图层」单独显示或隐藏零件、光线、辅助曲线。选择「只看光线」保留导入的光线组。「全部显示」恢复可见性。切换图层保留角度、平移和缩放。至少保留一项可见。只有一项几何且没有透明度选项时，不显示图层按钮。
4. 点零件或在零件列表中单独查看。此时按不透明方式显示该零件，暂时隐藏曲线，尺寸随零件切换。点「返回装配」恢复先前的图层组合。线框显示网格三角边。需要观察透明材质时请切回实体模式。

有网格时，外形尺寸取自整个装配或单个选中零件的轴对齐网格包围盒，隐藏零件、标记、光线都不会改变装配尺寸。纯曲线 STEP 改为显示曲线范围。STEP 和 IGES 按毫米读取。STL 和 OBJ 显示原始坐标尺寸，单位请向设计方确认。尺寸仅供预览，不加载外部引用与贴图。

## STEP 中的光线和辅助几何

网格导入器只提供曲面三角形。针对 STEP Part 21，[独立曲线读取器](../scripts/cad/stepCurves.js)另行检查几何集和线框表示，应用装配实例位置、方向与长度单位。支持直线段、折线、圆、圆弧等常见几何。实体拓扑边不会被重复画成光线。

- 按文件中的名称与颜色分组。明确带有 Rays、LightRays、光线、光路等名称的曲线组归入「光线」。其余放在「辅助曲线」。同组中的数字是绘制线段数或源曲线数。同一条光路可跨越多段。在同一组里没有独立编号的光线不能逐条筛选。
- 原始点随同一个相机投影，光线和辅助曲线叠加在模型上，能穿过镜筒查看。深浅背景下若原色难以辨认，会换用对比色。光线较多时减小线宽，保留所有已读取的段。未写入文件的光线不会生成。需要计算二维折射路径时，请使用[光学文件](Optics.md)。
- [透明度](../scripts/cad/stepAppearance.js)取自可唯一对应至实体的 STEP 表面显示样式。重名、冲突和部分面样式不做整件推断。图形加速与软件预览的透明叠加顺序可能有差异。透明度仅表示模型外观，不能用来推断光学透过率。
- 单个文件不超过 24 MiB，最多 1,000 个网格和 100 万个三角面。无 WebGL 2 时使用软件预览，最多 25,000 个三角面。独立图层索引上限为 20 万条 STEP 记录，曲线上限为 256 个分组、10 万个显示线段。遇到超限或不支持的独立曲线时会提示。实体导入失败时，仍可显示成功读取的独立曲线。

## 自测

取用合成的 [Beam.step](../UITests/CAD/Beam.step)。导入后应有两个不对称零件、12 段光线与一个定位圆。右滑、左滑和上下拖动时，观察两个零件的位置和下方坐标轴。双指扭转后依次隐藏光线、定位圆与任一零件，检查其余几何保持原位。「只看光线」应隐藏其余三项。点「全部显示」，选择「实体」切换文件透明度。再打开 [Mount.step](../UITests/CAD/Mount.step)，应只有三个零件。

[Swift 界面测试](../UITests/ProfessionalTests.swift)检查模型中央区域的像素变化，排除只有左下角的坐标轴转动的情况。合成模型和测试开关不会打入 IPA。

## 上游来源

| 组件 | 对应源代码 | 用途与授权 |
|---|---|---|
| Three.js 0.188.0 | [mrdoob/three.js r188](https://github.com/mrdoob/three.js/tree/ef8cc6431ec0caea30aa9326dcf5d55d83f77391) · [npm 包](https://registry.npmjs.org/three/-/three-0.188.0.tgz) | 视图、STLLoader、OBJLoader。[自由旋转](../scripts/cad/freeRotation.js)的计算参考 [TrackballControls](https://github.com/mrdoob/three.js/blob/ef8cc6431ec0caea30aa9326dcf5d55d83f77391/examples/jsm/controls/TrackballControls.js)。[MIT](../Resources/Legal/Three-LICENSE.txt) |
| occt-import-js 0.0.23 | [kovacsv/occt-import-js](https://github.com/kovacsv/occt-import-js/tree/c2148e54b456b571238d35cac037d304053d64b2) · [npm 包](https://registry.npmjs.org/occt-import-js/-/occt-import-js-0.0.23.tgz) | 使用发布包的 `dist/occt-import-js.js` 和 `dist/occt-import-js.wasm` 原件。[GNU LGPL 2.1](../Resources/Legal/OCCT-LICENSE.txt) |
| Open CASCADE Technology 7.6.1 | [Open-Cascade-SAS/OCCT](https://github.com/Open-Cascade-SAS/OCCT/tree/d2abb6d844231cb8f29be6894440874a4700e4a5) · [版本头文件](https://github.com/Open-Cascade-SAS/OCCT/blob/d2abb6d844231cb8f29be6894440874a4700e4a5/src/Standard/Standard_Version.hxx) | occt-import-js 的 `occt` 子模块，编入上述 WebAssembly 模块。[GNU LGPL 2.1](../Resources/Legal/OCCT-LICENSE.txt) 和 [Open CASCADE 例外 1.0](../Resources/Legal/OCCT-EXCEPTION.txt) |

[npm 元数据](https://registry.npmjs.org/occt-import-js/0.0.23)的 `gitHead` 对应上表中的 occt-import-js 提交。该提交的 [Git 树](https://api.github.com/repos/kovacsv/occt-import-js/git/trees/c2148e54b456b571238d35cac037d304053d64b2) 中，`occt` 指向上表的 OCCT 提交。单独下载主仓库源代码压缩包时，还需将对应的 OCCT 源码放入 `occt/` 目录。

两个 LGPL 组件的许可正文相同，随包保留一份。Open CASCADE 例外针对头文件材料，具体条件见[上游例外原文](https://github.com/Open-Cascade-SAS/OCCT/blob/d2abb6d844231cb8f29be6894440874a4700e4a5/OCCT_LGPL_EXCEPTION.txt)。重新分发时请一并保留归属、许可证、例外说明，并按相应许可提供对应源代码和替换所需的构建材料。

## 使用锁定版本构建

从 iToolbox 根目录运行。需要 Bash、Node.js 18 或以上和 npm。首次安装依赖时需要访问 npm。[构建脚本](../scripts/build-cad.sh)按[锁文件](../scripts/cad/package-lock.json)安装依赖。esbuild 0.25.12 仅在构建时使用，将 [viewer.js](../scripts/cad/viewer.js) 和用到的 Three.js 代码打成一个本地脚本。occt-import-js 的两个文件独立复制到 `build/CADKit/`。

```sh
bash scripts/build-cad.sh
bash scripts/test-cad.sh
shasum -a 256 build/CADKit/occt-import-js.js build/CADKit/occt-import-js.wasm
```

默认 npm 包的两个文件可按以下 SHA-256 校验。自行编译后校验值可能不同。

```text
3fb44ce11d00611f9b3f3c5775d520ebab48930c1f08279b7b1316f05f0d3379  occt-import-js.js
33391fc9d94ea5c869a6718488bf0a9a464222bac9bdc764dfe1690cef281952  occt-import-js.wasm
```

## 自行编译和替换导入模块

以下是[上游 Windows 构建说明](https://github.com/kovacsv/occt-import-js/blob/c2148e54b456b571238d35cac037d304053d64b2/README.md#how-to-build-on-windows)对应的源码准备步骤。在装有 Git 和 CMake 的 Windows 命令提示符中执行。上游子模块配置指向原 OCCT Git 服务，下面只将当前检出的子模块地址指向提供同一提交的官方 GitHub 仓库。核对 `git rev-parse` 的结果为 `d2abb6d844231cb8f29be6894440874a4700e4a5`。

```bat
git clone https://github.com/kovacsv/occt-import-js.git
cd occt-import-js
git checkout --detach c2148e54b456b571238d35cac037d304053d64b2
git config submodule.occt.url https://github.com/Open-Cascade-SAS/OCCT.git
git submodule update --init occt
git -C occt rev-parse HEAD
```

可以在这里修改源码。[上游安装脚本](https://github.com/kovacsv/occt-import-js/blob/c2148e54b456b571238d35cac037d304053d64b2/tools/setup_emscripten_win.bat)指定 Emscripten 3.1.69 和 MinGW 7.1.0 64 位。运行后从 `build\wasm\Release` 取出同时生成的 `occt-import-js.js` 和 `occt-import-js.wasm`。保留 `occtimportjs` 工厂及 `ReadStepFile`、`ReadIgesFile` 接口，或同步调整 iToolbox 的 `viewer.js`。

```bat
tools\setup_emscripten_win.bat
tools\build_wasm_win_release.bat
```

将这两个文件放到 Mac 上同一个目录，例如 `$HOME/occt-dist`。按[项目构建说明](../README.md)准备 Xcode 和其他工具，在 iToolbox 根目录执行。构建脚本会重新生成资源，所以替换目录需要传到最终构建命令。

```sh
export ITB_OCCT_DIST="$HOME/occt-dist"
bash scripts/build.sh compatible
cmp "$ITB_OCCT_DIST/occt-import-js.js" build/CADKit/occt-import-js.js
cmp "$ITB_OCCT_DIST/occt-import-js.wasm" build/CADKit/occt-import-js.wasm
```

要生成独立版，改用 `bash scripts/build.sh standalone`。安装后用已知尺寸的 STEP 和 IGES 检查导入、零件与视角。要恢复默认组件，执行 `unset ITB_OCCT_DIST` 后重新构建。
