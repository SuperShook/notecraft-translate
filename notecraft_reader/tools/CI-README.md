# CI 配置（暂未启用）

本文件是 GitHub Actions 的配置模板。因为推送用的 token 没有 `workflow` scope，
它不能随代码一起推上去。启用方式二选一：

1. **GitHub 网页手工添加**（不需要 token 权限）：仓库 → Add file → Create new file →
   文件名填 `.github/workflows/ci.yml` → 把本文件内容粘进去 → Commit。
2. **用带 workflow scope 的 token 推**：把本文件复制回 `.github/workflows/ci.yml`，
   然后 `git add .github && git commit && git push`。

内容：Windows runner 上跑 `flutter pub get` → `flutter analyze` → `flutter test`。
