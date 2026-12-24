# 3D 文件的本机组件与重建

**iToolbox 使用 Open CASCADE Technology 处理 STEP 和 IGES 几何数据。** 在「工具 → 专业工具 → 3D 文件」中选择模型。SwiftUI 管理文件、状态、零件选择和视角控制，本机 WebKit 视图使用 Three.js 显示网格。查看模型无需连接在线转换服务。存放在云盘的原件可能需要先下载。

STEP 和 IGES 按毫米生成网格。外形尺寸来自网格的轴对齐包围盒，只供预览。STL 和 OBJ 显示原始坐标尺寸，单位请向设计方确认。OBJ 仅读取所选文件中的几何数据。

## 上游来源

| 组件 | 对应源代码 | 用途与授权 |
|---|---|---|
| Three.js 0.188.0 | [mrdoob/three.js r188](https://github.com/mrdoob/three.js/tree/ef8cc6431ec0caea30aa9326dcf5d55d83f77391) · [npm 包](https://registry.npmjs.org/three/-/three-0.188.0.tgz) | 视图、OrbitControls、STLLoader 和 OBJLoader。[MIT](../Resources/Legal/Three-LICENSE.txt) |
| occt-import-js 0.0.23 | [kovacsv/occt-import-js](https://github.com/kovacsv/occt-import-js/tree/c2148e54b456b571238d35cac037d304053d64b2) · [npm 包](https://registry.npmjs.org/occt-import-js/-/occt-import-js-0.0.23.tgz) | 使用发布包的 `dist/occt-import-js.js` 和 `dist/occt-import-js.wasm` 原件。[GNU LGPL 2.1](../Resources/Legal/OCCT-LICENSE.txt) |
| Open CASCADE Technology 7.6.1 | [Open-Cascade-SAS/OCCT](https://github.com/Open-Cascade-SAS/OCCT/tree/d2abb6d844231cb8f29be6894440874a4700e4a5) · [版本头文件](https://github.com/Open-Cascade-SAS/OCCT/blob/d2abb6d844231cb8f29be6894440874a4700e4a5/src/Standard/Standard_Version.hxx) | occt-import-js 的 `occt` 子模块，编入上述 WebAssembly 模块。[GNU LGPL 2.1](../Resources/Legal/OCCT-LICENSE.txt) 和 [Open CASCADE 例外 1.0](../Resources/Legal/OCCT-EXCEPTION.txt) |

[npm 元数据](https://registry.npmjs.org/occt-import-js/0.0.23)的 `gitHead` 对应上表中的 occt-import-js 提交。该提交的 [Git 树](https://api.github.com/repos/kovacsv/occt-import-js/git/trees/c2148e54b456b571238d35cac037d304053d64b2) 中，`occt` 指向上表的 OCCT 提交。单独下载主仓库源代码压缩包时，还需将对应的 OCCT 源码放入 `occt/` 目录。

两个 LGPL 组件的许可正文相同，随包保留一份。Open CASCADE 例外针对头文件材料，具体条件见[上游例外原文](https://github.com/Open-Cascade-SAS/OCCT/blob/d2abb6d844231cb8f29be6894440874a4700e4a5/OCCT_LGPL_EXCEPTION.txt)。重新分发时请一并保留归属、许可证、例外说明，并按相应许可提供对应源代码和替换所需的构建材料。

## 使用锁定版本构建

从 iToolbox 根目录运行。需要 Bash、Node.js 18 或以上和 npm。首次安装依赖时需要访问 npm。[构建脚本](../scripts/build-cad.sh)按[锁文件](../scripts/cad/package-lock.json)安装依赖。esbuild 0.25.12 仅在构建时使用，将 [viewer.js](../scripts/cad/viewer.js) 和用到的 Three.js 代码打成一个本地脚本。occt-import-js 的两个文件独立复制到 `build/CADKit/`。

```sh
bash scripts/build-cad.sh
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
