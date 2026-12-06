# Resource Viewer

> Flutter 桌面应用（Windows / macOS / Linux）：多数据源统一收藏管理工具 —— 漫画、图包、PDF。

## 特性

- **多数据源**：统一 `FileSource` 抽象，本地目录已支持，SMB 规划中
- **文件浏览器**：网格 / 列表双视图、排序、面包屑导航、缩略图预览
- **查看器**：图片文件夹、PDF、压缩包三种 `ContentProvider` 翻页方案，双页模式、RTL 阅读、手势翻页
- **标签系统**：标签 CRUD、筛选栏、批量打标签、收藏标记
- **浏览位置记忆**：首页与各级浏览页面在数据重载后恢复滚动位置

## 快速开始

```bash
flutter pub get
flutter run -d windows     # 桌面目标
flutter test               # 单元测试 + Widget 测试
flutter analyze            # 静态分析
```

## 技术栈

| 方面 | 选择 |
|------|------|
| 架构 | MVVM + Repository（View → ViewModel → Repository → Service） |
| 状态管理 | Provider（`ChangeNotifier`） |
| 路由 | `go_router`（`StatefulShellRoute.indexedStack`，三 Tab 外壳） |
| 数据库 | `drift` + SQLite（WAL、外键级联） |
| 模型 | `freezed` 不可变 Domain Model 与 drift Data Model 分层 |
| 错误处理 | `Result<T>`（`Ok` / `Err`）+ `UiState` + `Progress<T>` |
| 测试 | `flutter_test` + `mocktail` + drift 内存数据库 |

## 项目结构

```text
lib/
  domain/        # 不可变领域模型、用例
  data/          # drift 表、数据模型、Repository
  services/      # 文件源、内容提供者、缩略图、组织策略
  ui/
    core/        # 主题、路由、导航会话等跨页面支撑
    features/    # home / sources / viewer / tags / settings
doc/             # PRD、技术设计、交互原型
test/            # domain / data / services / ui / integration
```

## 架构约束

- View 不持有业务状态，所有状态来自 ViewModel
- ViewModel 不使用 `try/catch`，错误由 Repository 包装为 `Result<T>`
- Service 抛原始异常，Repository 负责捕获并转换为领域错误
- 数据库每次连接必须执行 `PRAGMA foreign_keys = ON` 与 `PRAGMA journal_mode = WAL`
- SMB 密码不入库，仅存 `passwordStored` 标记，实际密码交付系统安全存储

更详细的约定见 [`AGENTS.md`](AGENTS.md) 与 [`doc/`](doc/)。

## 实施进度

| 阶段 | 内容 | 状态 |
|------|------|------|
| 1 | 项目骨架、路由、DI | ✅ |
| 2 | 数据层（drift + freezed + Repository） | ✅ |
| 3 | 本地源链路（浏览 / 缩略图 / 查看器 / 视图持久化） | ✅ |
| 4 | 标签系统 | ✅ |
| 5 | SMB 源 | ⬜ |
| 6 | 视频播放器 + 画廊模式 | ⬜ |
| 7 | 缩略图管线（LRU 缓存、首页网格） | ⬜ |
| 8 | 四种组织模式 + 自动判定 | ⬜ |
| 9 | PDF 渲染 | ⬜ |
| 10 | 高级功能（拆分资源、ResourcePicker、章节模式） | ⬜ |
| 11 | 压缩包阅读 | ⬜ |

## 许可

个人项目，默认未声明开源许可。如需使用请联系作者。