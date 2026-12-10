# Overview

注意：此文件人工手工维护，Agent 不要修改，如需修改需要审核或另建单独文档！

## 项目核心定位

- 个人网址收藏管理平台，是之前项目在 _local/slink的改造版
- 可社交化分享，建立个人影响和品牌

类似 Hacker News、Reddit 等书签/链接聚合类产品

## Todo

site favicon url fetcher

插件流程优化
- 收藏成功后，页面背景高亮 3s？
- 已收藏弹窗，允许修改title 或 note（插件中心中允许控制本地开关）

专题（如英语学习，AI 研究，区块链研究）
- 设计

用户公开主页，供他人参考查看（其实是按用户维度筛选）
- submitted
- collected

## 技术栈：

- phoenix1.8 + ash + ash_admin + ash_authentication

## Home links main page


- 稍后再看（Read later）
- 喜欢 Link、评分或推荐度

- tag search and pin

添加 tag 时，通过单独弹框方式添加 tag，在弹窗页面里可以添加更多 tag 上下文，如最近添加的 tag，同站点高频 tag，智能推荐 tag，用户通过点击推荐 tag 就能给 link 加 tag 或独自输入 tag（弹窗后默认聚焦输入框）

## 认证 & Admin

- 用户认证 主要作为 OIDC 客户端， 对接authx，本地代码在_local/authx，可参考 eim 实例，在 _local/eim

## 核心设计MVP

users
- allow_submit_at # 默认不可提交，完成资格认证后开通，审核人本身（而不是每条 links）
- 注册后可收藏已有 link

links
- title
- url # 全局唯一 url_key, 标准化 拒绝 file://、内网地址，提示可能携带 token 的查询参数
- submitter # 链接提交者，不可修改
- last editor # 只有submiter 和 admin 可 edit，另外写修改历史；将来可添加其它 user 提交 change-request
- desc
- tags
- inserted_at
- updated_at
- visibility # 默认 public，如设置为 private，则 仅 submiter 可见（如其它人又提交了同样的 url，说明此 url 并非专有或广为人知，如 localhost，则生成一条 change-request，供 submiter 或 admin 审批，鉴于是个人私有产品，实际中应该比较少见；已有 其它引用者时不能设置为 private）

user_links
- {link_id, user_id}
- private_note  # 个人备注
- title # 私有标题
- collected_at # 最近收藏时间；重复 collect 会刷新
- tags # 私有tag

tags
- name

sites  # links 派生
- name

link_change_requests
- submitter # 非当前 submit 时产生
- changes: note, tags, visibility
- status
- url

## Chrome extension

```
bunx wxt@latest init extension
✨ WXT project created with the svelte template.    

Next steps:    
  1. cd extension     
  2. bun install
```

目前已配置了ash_json_api 和 user的 api_key strategy，请仿照 eim (代码在_local/eim，插件在_local/eim/extension)
基于 wxt 构建一个网址收藏插件slink-collector，popup包括 Authx 登录，配置是否启动 网址收藏 开关，链接后端 api 的基准地址（开发是 http://localhost:4004，本地生产是https://slink2.s，正式生产slink2.fly.dev)，支持根据某个快捷键创建链接，自动填充当前网页 title 和 url等；popup中最好有开关 选择是否 在触发收藏快捷键时弹出表单让输入 tag或修改 title 等，可放在后边做，先梳理下技术方案 

## 竞品
