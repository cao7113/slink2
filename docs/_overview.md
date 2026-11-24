# Overview

项目定位为 个人用户 网址收藏管理平台，是之前项目在 _local/slink的改造版

最新技术栈：
- phoenix1.8 + ash + ash_admin + ash_authentication
- 用户认证 主要作为 OIDC 客户端， 对接authx，本地代码在_local/authx，可参考 eim 实例，在 _local/eim

分阶段执行

1 搭建用户认证，模式上可以完全照搬 eim现有实现
2 搭建admin管理，同样参考 eim，包括dev.admin task，lib/*_web/auth/
3 搭建个简单的首页，特别是顶部导航，参考 eim 模式

后续 
- 从 slink 迁移业务逻辑
- 重写 chrome 插件系统（基于 wxt，可参考 eim认证）