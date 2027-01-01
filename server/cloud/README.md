# 独立私人云资料库（Python 3.9+）

只运行新服务，不加载 `app.py` 或旧 SRS 接口。Mac 上传完成后，资料由独立服务器保存，Mac 可关机；手机客户端需连接同一 HTTPS 地址并携带 token。

## 启动（不会自动安装或部署）

1. 在服务器创建专用非 root 用户及私有数据目录，使用可信本地磁盘。数据目录及其父目录不得为符号链接，不允许其他用户写入。
2. 通过私有环境文件配置 `SHADOW_CLOUD_TOKEN`（至少 32 字符，推荐 `python3 -c 'import secrets; print(secrets.token_urlsafe(48))'` 生成）。不要提交 token、放入 URL 或命令行参数。环境文件权限设为 0600。
3. 导出该环境变量后启动：

   ```sh
   python3 server/cloud_library.py --host 127.0.0.1 --port 8091 --data-dir /var/lib/shadow-cloud --max-media-bytes 524288000 --max-storage-bytes 5368709120
   ```

4. 按实际路径修改 `shadow-cloud.service`；该示例要求先创建用户、目录及 `/etc/shadow-cloud.env`。由管理员自行安装和启动。
5. 修改 Caddyfile 域名，配置 DNS，由 Caddy 终止 HTTPS 并反代本地 8091。防火墙禁止公网直接访问 8091。示例无真实 token，无 CORS 通配符；不要开启记录 Authorization 或 URL 查询参数的代理日志。

## 固定客户端契约

全部 `/api/cloud/v1`（含 health）要求 `Authorization: Bearer <token>`。这是**私人单库**，token 即全库读写权限，不提供多用户隔离、账号、撤销列表或 SRS/学习进度同步；轮换 token 需重启并更新客户端。不能把旧 SRS 接口视为安全同步方案。

- `GET /health` → `{"version":"1","status":"ok"}`。
- `POST /materials` 接受 JSON `{id,title,sections}`，返回 manifest；已有 id 更新元数据并保留 media。小节/句子可附带可选 Mac 学习标注字段（小节 `startMs/endMs/startLabel/endLabel/wpm/level/levelBasis/difficulty/changes`；句子 `durMs/words[{w,t,e}]/changes[{type,from,to,hint}]/chunks`），服务端校验范围并原样保存，旧客户端忽略未知字段。
- `GET /materials` → `{items:[manifest]}`，只列出媒体上传成功的资料；`GET /materials/<id>` 可读取 draft。
- `PUT /materials/<id>/media` 接受有 Content-Length 的原始二进制，类型为 video/mp4、audio/mp4、audio/mpeg、audio/wav；返回 manifest。
- `GET/HEAD /materials/<id>/media` 支持单一 bytes Range（206），无效或多段范围返回 416。错误为 `{error:{code,message}}`（416 为无正文范围响应）。

以上路径均追加到 `/api/cloud/v1`。manifest 含 id、title、version、updatedAt、media、sections；media 为 null 或 `{filename,contentType,bytes,sha256}`。section 含 id/title/sentences；sentence 含 id/text/translation/startMs/endMs。首建 version=1，后续元数据及媒体修改递增。id 仅 ASCII 字母数字、下划线、连字符，长度 1–64。时间必须为非 bool 整数，0≤startMs<endMs≤604800000，同一节按 startMs 非递减。JSON 上限 2MiB；最多 500 节、每节 10000 句、总计 20000 句；标题最多 500 字符，句子/译文最多 20000 字符。

## 运维边界

- 默认单媒体 500MiB、总目录 5GiB；总配额包括清单、临时文件和孤立文件。原子替换期间需要同时容纳旧媒体、新媒体和新清单，因此临近配额时替换也可能返回 507。媒体超限返回 413，不接受 chunked；socket 读写超时为 15 秒，上传需连续发送。代理限制需和 CLI 配额保持一致。
- 单进程运行，一个目录只能由一个实例持有；独立写锁串行化上传与元数据修改，长上传仅阻塞其他写请求。health 不获取存储锁；列表/详情仅短暂获取快照锁，下载在锁内打开稳定文件句柄后释放锁传输，慢下载不阻塞读写，替换后已开始的下载继续读取旧版本。清单提交期间读取可能短暂等待磁盘持久化。不要用多个 worker 共享目录。传输按最多 1MiB 分块，不加载完整媒体、不解码或解析媒体。
- 仅上传用户已有且有权使用的文件；服务不下载外部资源，不解析受保护音乐，不生成或重建音乐。Content-Type 为调用方声明，不代表内容安全扫描。
- 磁盘写失败或短上传保留旧版本并清理本次文件；清单损坏、媒体缺失/大小异常、符号链接会安全失败，不会默默丢弃清单。崩溃可能留下被计入配额的临时或孤立文件；停机备份并人工核对 manifest 后再清理，勿盲删。
- 备份前停止服务，对整个私有数据目录做一致性备份，另外安全保存配置和 token；恢复到新目录后先验证再切换。定期检查磁盘空间、备份恢复及 TLS 续期。文件 fsync 和原子清单替换不是跨文件/断电事务，建议具备快照能力的磁盘及备份。

Focused test（仓库根目录）：`python3 -m unittest server.test_cloud_library -v`。


## 从 Mac 课程库导出（0.4）

```sh
SHADOW_CLOUD_TOKEN=... python3 tools/mac_library_export.py --list
SHADOW_CLOUD_TOKEN=... python3 tools/mac_library_export.py \
  --server https://152.136.109.23
# 局域网 HTTP 服务器：
SHADOW_CLOUD_TOKEN=... python3 tools/mac_library_export.py \
  --server http://192.168.1.9:8091 --allow-insecure-local
```

导出器以只读方式打开 `~/Library/Application Support/ParrotShadowing/shadowing.sqlite`，读取 `video_cache` 与 `~/Library/Application Support/ParrotShadowing/local_engine/media/<vid>.m4a`，逐门调用 `tools/cloud_upload.py`。可加 `--course-id <vid>` 只上传指定课程，或用 `--manifest-dir` 只导出清单。学习进度（progress/ls100）、FSRS 与收藏仍留在 Mac SQLite，Cloud v1 不提供同步接口。
