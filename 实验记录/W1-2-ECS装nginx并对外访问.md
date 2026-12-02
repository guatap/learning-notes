# W1-2 ECS 上装 Nginx 并对外提供访问

> 日期：2026-12-02 · 用时约 5h · 实例 `i-bp1a86e76ti3wa60gue5`
> 目标：一台新开的 ECS，从 `dnf install` 到浏览器能打开页面，全程自己动手。

---

## 一、今天要做什么（开工前先看这段）

一句话：**在一台空机器上装 nginx，让它能从公网访问。**

听起来是"装个软件"这么简单，但实际要打通 **4 层**，任何一层没开都访问不了：

```
① 安全组（云平台层）   ← 控制台配，拦的是公网进来的包
② firewalld（机器内）  ← ssh 里配，拦的是已经到机器上的包
③ nginx 进程（应用层）  ← systemctl start，得真的在监听 80
④ nginx 配置（应用层）  ← index.html 存不存在、root 路径对不对
```

**这四层的顺序不能乱**：外层不通，内层根本没法验证。你今天就撞上了第①层和第②层各一次。

---

## 二、做了什么（每一步 + 证据）

### 第 1 步：装 nginx

```bash
dnf install -y nginx
```

实际输出要点（**这是 Alibaba Cloud Linux，包管理器是 `dnf` 不是 `yum`**，虽然 `yum` 也还能用，它是 dnf 的软链接）：

| 包装了什么 | 版本 | 说明 |
|---|---|---|
| `nginx` | `1:1.24.0-3.0.2.al8.9` | 主程序 |
| `nginx-filesystem` | `1:1.24.0-3.0.2.al8.9` | 目录结构（`/etc/nginx`、`/usr/share/nginx/html`） |
| `alinux-logos-httpd` | `82.0-1.1.al8` | **阿里云定制包，提供 Apache 风格的测试页** ← 后面会出问题 |

共 3 个包、14 MB、装完占 1.9 M。

![安装 nginx](../截图--通常由项目截图/w1/简单的nginx/01-安装nginx-1.24.0与依赖包.png)

> **`.al8` 是什么意思**：al8 = Alibaba Cloud Linux 8 生态（Alinux 3 基于 RHEL 8），所以 `al8.9` 是给这套系统编译的版本号。

---

### 第 2 步：启动 + 开机自启 + 检查

```bash
systemctl start nginx     # 现在启动
systemctl enable nginx    # 开机自启（建 multi-user.target.wants 软链接）
systemctl status nginx    # 检查状态
```

输出关键行：

```
● nginx.service - The nginx HTTP and reverse proxy server
     Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled; ...)
     Active: active (running) since Wed 2026-12-02 16:16:43 CST; 14s ago
   Main PID: 13706 (nginx)
     CGroup: /system.slice/nginx.service
             ├─13706 nginx: master process /usr/sbin/nginx
             ├─13707 nginx: worker process
             └─13708 nginx: worker process
```

![nginx 服务运行中](../截图--通常由项目截图/w1/简单的nginx/02-nginx服务-active-running-已设开机自启.png)

**三个必须看懂的字段：**

| 字段 | 值 | 含义 |
|---|---|---|
| `Loaded:` 结束处 | `enabled` | 已开机自启（如果显示 `disabled` 就是没设成功） |
| `Active:` | `active (running)` | 正在运行（`failed` = 启动失败，`inactive (dead)` = 没启动） |
| `Main PID` + 下面的树 | `13706` 是 master，`13707`/`13708` 是 worker | **master 只负责管理，真正接请求的是 worker** |

> **面试点**：nginx 是 master-worker 模型。`worker_processes` 默认等于 CPU 核数（这台 2 核 → 2 个 worker），改配置后 `systemctl reload nginx` 会**平滑重启 worker 而不中断连接**（master 不退出），这是它比 `restart` 高级的地方。

---

### 第 3 步：机器内防火墙（firewalld）放行 80

```bash
firewall-cmd --add-port=80/tcp --permanent   # 写进永久配置（此时还没生效！）
firewall-cmd --reload                        # 把永久配置读进内存，这才生效
firewall-cmd --list-ports                    # 验证
```

实际输出：

```
Warning: ALREADY_ENABLED: 80:tcp
success
success
80/tcp
```

![firewalld 放行 80](../截图--通常由项目截图/w1/简单的nginx/04-firewalld放行80端口-永久生效.png)

**这里出现了一个 `Warning: ALREADY_ENABLED: 80:tcp`——说明 80 端口之前就已经放行过了。**

> **关键理解（今天最重要的一个概念）**：
> `--permanent` **不会立刻生效**，它只是写进磁盘的配置文件。
> `--reload` 才是"把磁盘上的配置重新加载进内存"。
> 所以正确顺序永远是：`--add-port ... --permanent` → `--reload` → `--list-ports` 验证。
> 少了 `--reload`，你会遇到"我明明放行了怎么还是不通"。

---

### 第 4 步：安全组放行 80

控制台 → 实例 → 网络与安全组 → 安全组规则 → 入方向：

| 授权策略 | 优先级 | 协议 | 访问来源 | 访问目的 | 描述 |
|---|---|---|---|---|---|
| 允许 | 100 | 自定义 TCP | `100.104.0.0/16` | SSH(22) | System created rule. |
| 允许 | 100 | 所有 ICMP-IPv4 | 任何位置 `0.0.0.0/0` | 全部(-1/-1) | System created rule. |
| 允许 | 100 | 自定义 TCP | 任何位置 `0.0.0.0/0` | HTTP(80) | System created rule. |

![安全组规则](../截图--通常由项目截图/w1/简单的nginx/03-安全组入方向规则-SSH限100.104.0.0-16-HTTP全开.png)

**注意三件事：**

1. **80 那条是系统自动创建的**（描述写 `System created rule.`），不是你手动加的
2. **22 只放行了 `100.104.0.0/16`** —— 这是阿里云内网保留网段，给 Workbench/云助手用的
3. **你自己家宽的 IP 还没单独放行 22** → 所以你本机 PowerShell `ssh -i` 大概率是连不上的

> **安全组 vs firewalld 的区别（面试必考）**：
>
> | | 安全组 | firewalld |
> |---|---|---|
> | 在哪 | 云平台（虚拟化层） | 机器操作系统内 |
> | 粒度 | 实例级 | 主机级 |
> | 状态 | **有状态**（出去过的流量，回来的自动放行） | 默认无状态（进出都要配，靠 conntrack 补救） |
> | 默认策略 | **拒绝**（只写允许，其余全关） | 默认拒绝入、允许出 |
> | 谁能改 | 控制台/API | ssh 进去改 |
>
> **一句话**：安全组是"门口保安"，firewalld 是"房门锁"。两层都在，两层都要开。

---

### 第 5 步：浏览器验证

访问 `http://8.136.217.225`：

![浏览器访问成功](../截图--通常由项目截图/w1/简单的nginx/05-浏览器访问公网IP-返回欢迎页.png)

页面显示：

```
Welcome to HTTP Server Test Page!
If you see this page, the httpd web server is successfully installed and working.
Further configuration is required.
Thank you for using apache httpd.
```

---

## 三、一个必须搞清楚的疑点（**这是今天最有价值的部分**）

**页面上写的是 `apache httpd`，不是 nginx。** 第一次看到会以为装错了。

### 证据链：四环，三环已闭环，最后一环待补

这个结论不能靠猜，要一环一环钉死：

| # | 断言 | 验证命令 | 状态 |
|---|---|---|---|
| ① | 页面内容是 Apache 风格 | 浏览器访问看页面文字 | ✅ 已见 |
| ② | 响应确实是 nginx 发的 | `curl -I http://127.0.0.1` | ✅ `Server: nginx/1.24.0` |
| ③ | `alinux-logos-httpd` 这个包提供 Apache 风格测试页 | `rpm -ql alinux-logos-httpd` | ✅ 提供 `/usr/share/testpage/index.html` |
| ④ | **`/usr/share/nginx/html/index.html` 这个文件是谁装的** | `rpm -qf /usr/share/nginx/html/index.html` | ⚠️ **待补** |

### ② 响应方是 nginx

```bash
curl -I http://127.0.0.1
```

```
HTTP/1.1 200 OK
Server: nginx/1.24.0
Date: Wed, 02 Dec 2026 09:22:47 GMT
Content-Type: text/html
Content-Length: 452
Last-Modified: Thu, 01 Jul 2021 09:21:13 GMT
Connection: keep-alive
ETag: "60dd8909-1c4"
Accept-Ranges: bytes
```

![curl 本机响应头](../截图--通常由项目截图/w1/简单的nginx/06-实例内curl本机-响应头Server-nginx-1.24.0.png)

**`Server: nginx/1.24.0`** —— 响应头明确写着是 nginx 发的，和 `dnf` 装的版本号完全对上。

### ③ 那个包确实提供 Apache 风格测试页

```bash
rpm -ql alinux-logos-httpd
```

```
/usr/share/licenses/alinux-logos-httpd
/usr/share/licenses/alinux-logos-httpd/COPYING
/usr/share/testpage
/usr/share/testpage/index.html
```

**这个包只装了 4 个文件，其中 `/usr/share/testpage/index.html` 就是那个 Apache 风格的测试页。**

### ④ 站点根目录查证：是**真目录**，不是软链接

```bash
ls /usr/share/nginx/html/
ls -ld /usr/share/nginx/html
```

```
404.html  50x.html  icons/  index.html  nginx-logo.png  poweredby.png

drwxr-xr-x 3 root root 4096 Dec  2 16:16 /usr/share/nginx/html
```

**两个关键发现：**

1. **`ls -ld` 显示是 `drwxr-xr-x` 的真目录，不是 `lrwxrwxrwx` 的软链接**——我上一版猜的"可能 A：软链接指向 testpage"**猜错了**
2. **目录里同时有 `nginx-logo.png`、`poweredby.png`、`404.html`、`50x.html`**——这些是 **nginx 自带的默认文件**，说明 `/usr/share/nginx/html` 确实是 nginx 自己的站点根目录

再看 `index.html` 的真实内容：

```bash
cat /usr/share/nginx/html/index.html
```

```html
<!DOCTYPE html>
<html>
<head>
<title>HTTP Server Test Page</title>
...
<h1>Welcome to HTTP Server Test Page!</h1>
<p>If you see this page, the httpd web server is successfully installed and
working. Further configuration is required.</p>

<p><em>Thank you for using apache httpd.</em></p>
</body>
</html>
```

**结论修正**：nginx 的站点根目录是它自己的真目录，但**其中 `index.html` 这个文件被换成了 Apache 测试页的内容**，而 `nginx-logo.png`、`404.html` 等其它文件仍是 nginx 原装的。

所以"**覆盖 index.html**"这个说法在**结果上是成立的**，只是机制不明——不是软链接，是这个文件本身被替换了。

### 4.1 最后一环：谁装了这个 index.html

```bash
rpm -qf /usr/share/nginx/html/index.html    # 查这个文件属于哪个包
ls -l /usr/share/nginx/html/index.html      # 看它的时间戳和大小
```

`rpm -qf` 会直接告诉你是哪个 rpm 拥有这个文件，这是唯一权威答案。三种可能：

- 报 `nginx`（说明 nginx 包自己就带这个 index.html）
- 报 `alinux-logos-httpd`（则该包除 `/usr/share/testpage` 外的文件是脚本装的，`rpm -ql` 不显示）
- 报 `not owned by any package`（说明是某包的 `%post` 脚本拷过去的）

> **这里有个坑值得记**：`rpm -ql` 只列**包内声明的文件**，不列 `%post`/`%pre` 等安装脚本**运行时生成或拷贝的文件**。所以"`rpm -ql` 里没有 → 不是它装的"这个推论是**不严谨的**——这是我上一版犯的错。


**找到哪一条，证据链就彻底闭合了。** 这一步是真正的"能扛住追问"——面试官问"你怎么知道是谁装的"，你可以从"页面长这样"一路讲到"`rpm -qf` 指向的包"。

### 从响应头还能读出的信息（面试加分）

| 字段 | 值 | 说明 |
|---|---|---|
| `HTTP/1.1 200 OK` | 200 | 正常返回（404 找不到、403 没权限、502 后端挂了） |
| `Server:` | `nginx/1.24.0` | **响应方身份**，与 `dnf` 装的版本一致 |
| `Content-Length:` | `452` | 首页只有 452 字节，是**默认页**不是自己的网站 |
| `Last-Modified:` | `2021-07-01` | **文件修改时间**，2021 年 → 随 rpm 发下来从没改过 |
| `ETag:` | `"60dd8909-1c4"` | 文件指纹，浏览器用它判断"有没有变"，没变返回 304 走缓存 |
| `Accept-Ranges: bytes` | — | 支持断点续传/分段下载 |

> **`Last-Modified: 2021-07-01` 这个细节很关键**：如果是我写的页面，修改时间必然是今天。日期停在 2021 年，说明它随安装包一起发下来，从没被改过。

**再确认一下端口归属：**

```bash
ss -tnl | grep :80
```

期望看到 `users:(("nginx",pid=...,fd=...))` —— 明确是 nginx 进程在监听。

> **面试怎么用这段**：面试官问"你怎么确认一个服务真的在跑"，多数人答 `systemctl status`。你可以答：
>
> "`systemctl status` 只证明**进程起来了**，不证明**端口在监听**、更不证明**响应正确**。我的做法是三层验证——`systemctl status` 看进程 → `ss -tnl` 看端口归属 → `curl -I` 看响应头和状态码。
>
> 我遇到过 nginx 进程正常、但页面显示的是 Apache 测试页的情况，一度以为装错了。`curl -I` 看到 `Server: nginx/1.24.0`，确认响应确实来自 nginx；`rpm -ql alinux-logos-httpd` 查到这个包提供了一份 Apache 风格的测试页在 `/usr/share/testpage/`。
>
> **中间我还走了一条弯路**：一开始我推断是那个包"覆盖"了 nginx 的首页，因为 `rpm -ql` 里确实没有 `/usr/share/nginx/html/index.html`。但 `rpm -ql` **只列包内声明的文件，不列安装脚本运行时拷贝的文件**，所以"清单里没有就等于不是它装的"这个推论是错的。正确的命令是 `rpm -qf /usr/share/nginx/html/index.html`——直接问系统这个文件属于哪个包。"

---

## 四、踩的坑

### 坑 1：Workbench 被安全组拦住（已记档 W1-1）

我以为"只放行自己家宽的 22 端口"最安全，结果 Workbench 连不上。
**根因**：Workbench 不是走我本机网络，而是走阿里云自己的服务器，源地址是 `100.104.0.0/16`。
**详见**：[踩坑记录/W1-1-Workbench被安全组拦截.md](../踩坑记录/W1-1-Workbench被安全组拦截.md)

### 坑 2：把 `https` 当 `http` 访问

地址栏输 `https://8.136.217.225` 打不开，去掉 `s` 才行。
**根因**：`http` 默认端口 **80**，`https` 默认端口 **443**。我只放行了 80，也没配 SSL 证书，443 上什么都没有。

| 协议 | 默认端口 | 我这台机器 |
|---|---|---|
| `http://` | 80 | ✅ 已放行 + nginx 在监听 |
| `https://` | 443 | ❌ 没放行、没证书、nginx 没配 |

> **浏览器行为**：输 `https://IP:80` 会失败，因为协议和端口不匹配。要么写全 `http://IP:80`，要么只写 `http://IP`（省略即默认 80）。

### 坑 3：漏了 `--` 导致命令不生效

`firewall-cmd --reload` 我一度写成 `firewall-cmd reload`，参数不生效，界面一直刷新没用。
**教训**：Linux 命令的参数前缀是强制的。`--reload` 和 `reload` 对 `firewall-cmd` 来说是两回事，前者是选项，后者会被当成非法参数或子命令。**报错信息一定要读**，`firewall-cmd` 会明确告诉你哪个参数不认识。

---

## 五、认知变化（面试素材）

**我以为**：服务起来了，浏览器就能访问。
**实际**：从浏览器到 nginx 中间有 4 道关卡，任何一道没开都是"打不开"，而且**表象不同**：

| 卡在哪 | 浏览器表现 | 原因 |
|---|---|---|
| 安全组拒绝 | **超时**（转圈很久然后报错） | 包被丢弃，不回任何响应 |
| firewalld 拒绝 | **拒绝连接** | 主动回了 TCP RST |
| nginx 没监听 | **拒绝连接** | 端口没人 LISTEN |
| nginx 配置错 | **502 / 403 / 404** | 能连上，但业务层出错 |

> **"超时" vs "拒绝连接"能瞬间把排查范围砍一半**——超时说明包根本没到机器（安全组/DNS/网络问题），拒绝连接说明包到了但没进程接（firewalld/nginx 没起）。这一条面试说出来，对方就知道你真排过障。

---

## 六、自检清单

- [x] `dnf install nginx` 成功，装的是 `1.24.0` + `alinux-logos-httpd` + `nginx-filesystem`
- [x] `systemctl start/enable nginx` 成功，`Active: active (running)`
- [x] `firewall-cmd --add-port=80/tcp --permanent` 执行后有 `--reload`
- [x] `firewall-cmd --list-ports` 输出 `80/tcp`
- [x] 安全组入方向有 HTTP(80) 允许规则
- [x] 浏览器 `http://8.136.217.225` 能看到页面
- [x] **`curl -I http://127.0.0.1` 返回 `Server: nginx/1.24.0`** ← 已证明响应来自 nginx
- [x] **`rpm -ql alinux-logos-httpd` 确认该包提供 `/usr/share/testpage/index.html`**
- [x] **`ls -ld /usr/share/nginx/html` 确认是真目录（非软链接），目录里同时有 nginx 自带的 logo/404.html**
- [x] **`cat /usr/share/nginx/html/index.html` 确认内容就是 Apache 测试页**
- [x] **本机 PowerShell 用 `.pem` 密钥登录成功**（`ssh -i` 一次过，没遇到权限报错）
- [ ] `rpm -qf /usr/share/nginx/html/index.html` 查出这个 index.html 属于哪个包 ← 待补（证据链最后一环，非必须）

---

## 七、密钥登录（W1 Day2 任务 1）

```powershell
PS C:\Users\g2894> D:
PS D:\> ssh -i D:\dsh\aliyun\keys\_w1-key.pem root@8.136.217.225

Welcome to Alibaba Cloud Elastic Compute Service !

Updates Information Summary: available
    3 Security notice(s)
        3 Important Security notice(s)
Run "dnf upgrade-minimal --security" to apply all updates.
Last login: Wed Dec  2 16:36:45 2026 from 36.143.218.43
[root@iZbp1a86e76ti3wa60gue5Z ~]#
```

![PowerShell 密钥登录成功](../截图--通常由项目截图/w1/密钥登录/01-PowerShell用pem密钥登录成功.png)

**第一次就成功了，没出现 `WARNING: UNPROTECTED PRIVATE KEY FILE!`** —— 说明前面的 `icacls` 两条命令（`/inheritance:r` + `/grant:r "(R)"`）生效了，把继承权限清干净、只留了自己的读权限。

### 登录成功那几行输出，每一行都有信息

| 输出 | 含义 |
|---|---|
| `Welcome to Alibaba Cloud Elastic Compute Service !` | 阿里云的 `/etc/motd`，证明这是一台 ECS 而不是本地虚拟机 |
| `3 Security notice(s)` / `3 Important` | **系统有 3 个重要安全更新没打**——`dnf upgrade-minimal --security` 就是打这些补丁 |
| `Last login: ... from 36.143.218.43` | **上一次登录的来源 IP**。这条在安全排查时非常有用：如果这个 IP 不是你，说明有人登过 |

> **面试点：`Last login` 是排查入侵的第一条命令。**
> 发现服务器异常（CPU 打满、莫名进程）时，`last` / `lastb` / `lastlog` 三个命令能查出：谁登过、从哪登的、失败尝试多少次。
> `lastb` 看失败记录，如果某个 IP 有几百次失败尝试，那就是在被爆破。

### 顺手看一个现象：`\` 路径 vs `/` 路径

我这条命令里写的是 `D:\dsh\aliyun\keys\_w1-key.pem`（反斜杠，Windows 风格），能成功——因为 PowerShell 的 `ssh` 是原生 Windows 程序，认反斜杠。

如果换成 WSL 或 Git Bash，就必须写成 `/mnt/d/dsh/aliyun/keys/_w1-key.pem`。**同一个文件，不同环境的路径写法不一样**，这是跨平台操作最常见的翻车点。

---

## 八、下一步（W1 剩余）

| 任务 | 关键命令/入口 | 验收 |
|---|---|---|
| ~~密钥登录~~ | ~~`ssh -i D:\dsh\aliyun\keys\w1-key.pem root@IP`~~ | ✅ **已完成** |
| 云盘扩容 | 控制台扩容 → `growpart /dev/vda 1` → `xfs_growfs /` | `df -hT` 看到容量变大，不用重启 |
| 快照 + 回滚 | 控制台打快照 → 删个文件 → 回滚 | 文件回来了 |
| 自定义镜像 | 控制台创建镜像 → 用它开新机器 | 新机器装好了 nginx |
| UserData | 创建时填脚本 | `cat /var/log/cloud-init-output.log` 有输出 |
| 打安全补丁 | `dnf upgrade-minimal --security` | 再登录时 `0 Security notice(s)` |
