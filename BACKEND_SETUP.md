# 智能经营工作台：后台接入准备

## 当前状态
- 前端仍由 GitHub Pages 发布。
- 当前库存导入保存在浏览器本地，不是云端数据库。
- 本仓库已准备 Supabase 初始数据库结构，尚未连接任何 Supabase 项目。

## 推荐架构
- 前端：现有 GitHub Pages 工作台
- 认证：Supabase Auth（邮箱登录）
- 数据库：Supabase PostgreSQL
- 权限：Postgres Row Level Security（RLS）
- 角色：admin、manager、operator、procurement、finance

## 启用步骤
1. 在 https://supabase.com 创建项目。
2. 打开项目的 SQL Editor。
3. 将 `supabase/schema.sql` 全部内容粘贴执行。
4. 在 Authentication 中启用 Email 登录。
5. 创建首个账号。
6. 在 SQL Editor 将首个账号提升为管理员（把邮箱替换成自己的邮箱）：
   ```sql
   update public.profiles
   set role = 'admin'
   where user_id = (select id from auth.users where email = 'YOUR_EMAIL');
   ```
7. 从 Project Settings -> API 获取 Project URL 和 Publishable key。只提供这两个公开配置给前端接入；绝对不要提供 service_role / Secret key。

## 安全说明
- RLS 已启用；角色权限在数据库端检查，不依赖前端隐藏菜单。
- 新注册账号默认是 operator，不能自行提升权限。
- 管理员角色分配需由数据库管理员执行。
- 不要把密码、service_role key、Secret key 提交到 GitHub。
- 当前 SQL 是单公司工作区的第一版基础结构，尚未实现多公司/多租户隔离、邀请邮件和完整操作日志覆盖。

## 下一步
取得 Supabase Project URL 和 Publishable key 后，才开始修改前端：
- 登录 / 退出
- 读取 profiles 角色
- 将业务录入写入 business_records
- 将库存 CSV 导入写入 inventory_snapshots
- 驾驶舱从云端聚合读取数据
- 保留本地导入数据迁移与回滚方案
