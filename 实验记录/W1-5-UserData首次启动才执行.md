# W1-5 · UserData：只在首次启动执行一次

> 日期：2026-12-05（W1 第 5 天）
> 用时：约 2h（含排查）
> 涉及：ECS 实例自定义数据（UserData）/ cloud-init / 实例元数据服务 / 系统盘初始化 / firewalld
> 结论一句话：**UserData 不是"配置文件"，是"一次性施工单"。机器已经交付过，再递施工单没用——必须让 cloud-init 重新认为这是一台新机器。**

---

## 一、今天要做什么

计划原文（`周计划/W1-云基础与ECS.md` 第 191–221 行）安排了三件事：

| 时间 | 计划内容 | 计划验收 |
|---|---|---|
| 14:10–16:10 | 概念：UserData、实例元数据 `100.100.100.200`、EIP 与固定公网 IP 的区别、云助手 | 能说出元数据服务能拿到哪些信息 |
| 16:25–18:25 | 动手：① UserData 脚本开机自动装 nginx 并放自定义首页 → 开新机器验证 ② `curl 100.100.100.200/latest/meta-data/` 拿实例 ID/地域/内网 IP ③ 解绑绑定 EIP | 新机器开机自动有网站；元数据能取到值 |
| 19:15–20:45 | 产出：`learning-notes/05-UserData与元数据.md` | 写出"UserData 执行失败怎么排查" |

**实际发生了什么**：第 ① 项第一次**没有执行**。排查了近两个小时，最后靠 `cloud-init clean --logs --seed` 强制重跑才成功。第 ② ③ 项顺延。

这一篇的重点不是"我配置成功了"，而是**"它没生效时我是怎么一步步定位到根因的"**——后者才是面试里真正值钱的部分。

---

## 二、做了什么（时间线）

### 2.1 第一次尝试：填了脚本，什么都没发生

用「我的试用进度 → 创建更多试用 ECS」建的机器（实例 `i-bp151dijoii856i4v15x`，公网 `101.37.236.43`）。这个入口进去的创建页**只有四个可选项**：地域、规格、镜像、系统盘容量。

> 官方《ECS 试用攻略》原文：**"领取免费额度后，创建免费 ECS 仅支持从「我的试用进度」区域，单击「创建更多试用 ECS」进入。"**（https://help.aliyun.com/zh/ecs/user-guide/ecs-free-trial ）
> 该页是面向新手的简化表单，**不提供** VPC/交换机/公网 IP、安全组、高级选项 → 用户数据。
> 而且**实例创建成功后立即自动启动**，中间没有"已创建但未启动"的空档。

所以 UserData 只能在机器建好之后去「全部操作 → 设置用户数据」补填。那个弹窗底部写着"最大支持 32 KB。"，点确定后页面提示保存成功。

然后——**什么都没有发生**。

### 2.2 第一轮误判：怀疑脚本格式

先导出 cloud-init 的日志：

```
2026-12-05 07:01:08,334 - schema.py[WARNING]: Invalid cloud-config provided: Please run 'sudo cloud-init schema --system' to see the schema errors.
Cloud-init v. 23.2.2-9.0.1.1.al8 running 'single' at Sat, 05 Dec 2026 07:01:08 +0000. Up 11.19 seconds.
Cloud-init v. 23.2.2-9.0.1.1.al8 running 'modules:config' at Sat, 05 Dec 2026 07:01:10 +0000. Up 12.64 seconds.
Cloud-init v. 23.2.2-9.0.1.1.al8 running 'modules:final' at Sat, 05 Dec 2026 07:01:11 +0000. Up 13.90 seconds.
Cloud-init v. 23.2.2-9.0.1.1.al8 finished at Sat, 05 Dec 2026 07:01:11 +0000. Datasource DataSourceAliYunLocal. Up 14.27 seconds
```

看到 `Invalid cloud-config` 就去查脚本字节。三条命令确认元数据里存的到底是什么：

```bash
curl http://100.100.100.200/latest/user-data | head -c 40 | od -c
```

```text
0000000   #   !   /   b   i   n   /   b   a   s   h  \n  \n   #       -
0000020  ...
```

```bash
curl http://100.100.100.200/latest/user-data | head -5
```

```text
#!/bin/bash

# —— 第一步：等网络就绪 ————————
for i in $(seq 1 12); do
    if curl -s -m 2 -o /dev/null http://100.100.100.200/latest/meta-data/instance-id; then
```

```bash
sudo cloud-init schema --system
```

```text
Invalid cloud-config /var/lib/cloud/instances/i-bp151dijoii856i4v15x/cloud-config.txt
Error: Cloud config schema errors: format-l1.c1: No valid cloud-init user-data header in /var/lib/cloud/instances/i-bp151dijoii856i4v15x/cloud-config.txt.
Expected first line to be one of: #!, ## template: jinja, #cloud-boothook, #cloud-config, #cloud-config-archive, #cloud-config-jsonp, #include, #include-once, #part-handler
Error: Invalid cloud-config schema: user-data
```

**结论：脚本格式完全没问题。** 偏移 0 就是 `#`，如果有 BOM 会是 `357 273 277`，没有；没有前导空行；没有 `\r`。第一行就是 `#!/bin/bash`，cloud-init 认得。

是 cloud-init 把它落盘成了 `cloud-config.txt` 并拿去按 YAML 校验——它**根本没打算当 shell 脚本执行**。

### 2.3 真正的判据：`Up` 时间

日志最后一行 `Up 14.27 seconds`。

**cloud-init 整个流程只花了 14 秒。** 而脚本里第一步就是 `dnf install -y nginx`，那三个包总共 14 MB，光下载就不止十几秒。**它根本没跑过。**

这一条比任何日志内容都硬：日志里没有 `[userdata]` 输出、没有 `dnf` 输出，只有 cloud-init 自己那五行。

### 2.4 根因：UserData 只在"首次启动"执行一次

查官方文档（https://help.aliyun.com/zh/ecs/user-guide/customize-the-initialization-configuration-for-an-instance ）：

- 用户数据**仅在实例首次启动时执行一次**
- 重启（reboot）**不会**执行
- 更换操作系统、重新初始化系统盘**会**执行
- 用自定义镜像创建的实例**不会**执行（镜像里已带 `/var/lib/cloud/` 的初始化记录）

cloud-init 判断"是否首次"靠的是 **instance-id 有没有变**。这台机器已经启动过一次，instance-id 没变，所以：

1. 它发现元数据里有一份从没见过的 user-data
2. 但按规则不该执行
3. 于是退回"尝试把它当 cloud-config 解析"
4. 解析失败 → 记一条 `Invalid cloud-config` 警告
5. 放弃，继续正常启动

**那条警告是结果，不是原因。** 我第一轮把它当成了原因，方向就偏了。

### 2.5 修法：让 cloud-init 重新认为"这是新机器"

不需要重开机器，不需要重新初始化系统盘（那会清数据）：

```bash
sudo cloud-init clean --logs --seed
```

| 部分 | 作用 |
|---|---|
| `cloud-init clean` | 清除"我已经初始化过"的记录 |
| `--seed` | 连缓存的种子数据一起清，强制下次启动重新去 `100.100.100.200` 拉 user-data |
| `--logs` | 清空日志，让新日志只含这次运行 |

然后：

```bash
sudo reboot
```

`reboot` = 重启。

### 2.6 成功：三个独立证据

**证据一：`Up` 时间从 14 秒变成 29 秒**

```bash
grep "Up " /var/log/cloud-init-output.log | tail -1
```

```text
Cloud-init v. 23.2.2-9.0.1.1.al8 finished at Sat, 05 Dec 2026 07:15:11 +0000. Datasource DataSourceAliYunLocal.  Up 29.43 seconds
```

多出来的 **15 秒**就是 `dnf install nginx` 花的。这个数字骗不了人。

![cloud-init 日志：dnf 安装完成 + [userdata] 全部完成 + Up 29.43 秒](<../截图--通常由项目截图/w1/用户数据UserData/01-cloud-init日志-userdata全部完成-Up29秒.png>)

**证据二：脚本最后一行输出了**

```
Installed:
    alinux-logos-httpd-82.0-1.1.al8.noarch
    nginx-1:1.24.0-3.0.2.al8.9.x86_64
    nginx-filesystem-1:1.24.0-3.0.2.al8.9.noarch
Complete!
Created symlink /etc/systemd/system/multi-user.target.wants/nginx.service → /usr/lib/systemd/system/nginx.service.
...
[userdata] 全部完成
Cloud-init v. 23.2.2-9.0.1.1.al8 finished at Sat, 05 Dec 2026 07:15:11 +0000. Datasource DataSourceAliYunLocal.  Up 29.43 seconds
```

`[userdata] 全部完成` 是脚本自己最后一行 `echo` 出来的，它出现了，说明**执行到最后一行都没断**。中间那段 `Installing / Verifying / Complete!` 是 `dnf` 的真实输出。

顺带确认服务起来了：

```bash
systemctl status nginx
```

```text
● nginx.service - The nginx HTTP and reverse proxy server
     Loaded: loaded (/usr/lib/systemd/system/nginx.service; enabled; vendor preset: disabled)
     Active: active (running) since Sat 2026-12-05 15:15:08 CST; 2min 40s ago
   Main PID: 1229 (nginx)
```

**证据三（最强）：从机器外面能看到**

![浏览器访问公网 IP 显示 Deployed by UserData](<../截图--通常由项目截图/w1/用户数据UserData/02-浏览器访问-Deployed-by-UserData.png>)

页面内容：

```text
Deployed by UserData
Instance: i-bp151dijoii856i4v15x
Time: Sat Dec 5 03:15:11 PM CST 2026
```

**为什么这一条最强**——它是从云平台外部、用一台完全无关的设备看到的：

- `Instance: i-bp151dijoii856i4v15x` 与当前机器 ID 一致 → 排除"看到的是浏览器缓存的旧页面"
- `Time:` 是脚本执行那一刻 → 排除"后来手动改的"

**这个设计值得复用**：把只能翻日志看的东西，变成一个浏览器就能验证、还能截图进作品集的证据。以后每个自动化实验都让脚本写下自己的实例 ID 和时间戳。

### 2.7 顺带验证的两层防火墙

日志里出现：

```
Created symlink /etc/systemd/system/dbus-org.fedoraproject.FirewallD1.service
Created symlink /etc/systemd/system/multi-user.target.wants/firewalld.service
```

说明脚本执行了 `systemctl enable firewalld`。但 **`enable` ≠ `start`**——浏览器能打开只证明安全组通了，不能证明机器内 firewalld 放行了 80。

```bash
systemctl is-active firewalld
```

```text
active
```

```bash
firewall-cmd --list-ports
```

```text
80/tcp
```

![验证 firewalld 运行中且永久放行 80](<../截图--通常由项目截图/w1/用户数据UserData/03-验证-firewalld运行中且放行80.png>)

两层都通了，这次访问不是"运气好"。

### 2.8 EIP：把公网 IP 从机器上摘下来

做完上面几步后紧接着做了这一件，因为它和"节省停机模式会释放公网 IP"是同一个知识点的两面。

在 EIP 控制台看到的结果：

![控制台 EIP 列表：已分配并绑定 i-bp151dijoii856i4v15x](<../截图--通常由项目截图/w1/EIP弹性公网IP/02-控制台EIP列表-已分配并绑定i-bp151dijoii856i4v15x.png>)

| 字段 | 值 |
|---|---|
| EIP 实例 ID | `eip-bp1va4en8i2ebwqeecptu` |
| IP 地址 | `101.37.236.43` |
| 绑定实例类型 / ID | ECS 实例 `i-bp151dijoii856i4v15x` |
| IP 状态 | 已分配（绿色 ✓） |
| 带宽 | 100 Mbps 按使用流量 |
| 操作列 | 解绑资源 |

浏览器访问同一个 IP，页面照旧：

![浏览器访问 101.37.236.43 —— Deployed by UserData](<../截图--通常由项目截图/w1/EIP弹性公网IP/01-绑定EIP后浏览器访问-公网IP换为101.37.236.43.png>)

**关键点：IP 地址一点没变，还是 `101.37.236.43`。**

这说明我做的不是"申请一个新 EIP 再绑上去"，而是**「固定公网 IP 转换为弹性公网 IP」**——原 IP 原地变成 EIP，地址保持不动。操作路径：ECS 控制台 → 实例详情 → 全部操作 → 网络和安全组 → **公网IP转换为弹性公网IP**，确认即可（官方文档：[固定公网IP转为弹性公网IP](https://help.aliyun.com/zh/ecs/user-guide/convert-the-public-ip-address-of-an-instance-in-a-vpc-to-an-eip)）。

转换完成后，实例详情页的**「公网IP」一栏变空，「弹性公网IP」一栏才有值**——两个字段是两个资源，别混。

#### 转换到底改变了什么

| | 固定公网 IP（转换前） | EIP（转换后） |
|---|---|---|
| 归属 | 实例的附属属性 | **独立资源，有自己的 ID**（`eip-bp1va4en8i2ebwqeecptu`） |
| 能否解绑 | ❌ 不能，只能随实例删除 | ✅ 可随时解绑、绑到别的 ECS / SLB / NAT 上 |
| 节省停机时 | **被回收**，下次启动发新 IP | **不受影响，保留** |
| 释放实例后 | 跟着消失 | **还在**（继续计费，要手动释放） |
| 能否转回 | — | ❌ **不可逆**，转不回固定公网 IP |

第 3 行是最实用的一条。之前 Day2 遇到"停止实例后公网 IP 消失"，根源就是固定公网 IP 属于计算资源、会被节省停机一起释放。转成 EIP 之后就解决了——这也是官方文档里明确建议的操作顺序：**打算用节省停机模式，就先转 EIP，否则每次开机 IP 都变**。

#### 花了多少钱

这次转换本身**免费**，转换后计费方式不变（仍是按使用流量）。但结构变了，变成两笔：

| 费用项 | 单价 | 这次收不收 |
|---|---|---|
| EIP 配置费（公网 IP 保有费） | 杭州 0.02 元/小时/个 ≈ 0.48 元/天 | **免收**——BGP 线路 EIP 直接绑 ECS 且账号配额 ≤2000 个，官方明文免配置费 |
| 公网流量费 | 杭州 0.8 元/GB（2024-12-17 后由 CDT 结算） | 只在**出方向**收；试用额度含内地 20GB/月，这点访问量远远不到 |

> 官方依据：[按量付费 EIP 计费](https://help.aliyun.com/zh/eip/pay-as-you-go/)。注意"免收配置费"有个前提是**直接绑在 ECS 上**——如果哪天绑到 CLB / NAT 网关 / 弹性网卡，就从那一刻起按 0.02 元/小时收费。这是后面 W2 建 NAT 网关时要盯的账。

#### 一个意外发现：这行字泄露了元数据模式

EIP 列表"绑定实例类型/ID"那一格里，ECS 实例下面还写着**「普通模式」**。

这不是 EIP 的字段，是它把绑定实例的元数据访问模式顺手显示出来了。也就是说：**我这台机器的元数据服务仍是普通模式（无需 token 即可访问），加固模式没开。** 这正好和 W1-5 没做完的那一项对上——加固模式是待办，界面本身就是证据。

### 2.9 释放 EIP：公网地址彻底消失

最后把它释放掉。列表回到初始化状态：

![释放 EIP 后列表为空 —— 只剩创建入口](<../截图--通常由项目截图/w1/EIP弹性公网IP/03-释放EIP后列表为空-公网IP已彻底消失.png>)

| 释放前 | 释放后 |
|---|---|
| 共 1 条：`eip-bp1va4en8i2ebwqeecptu` / `101.37.236.43` / 已分配 | **共 0 条**，页面只剩「创建弹性公网IP」「申请特定EIP」两个按钮 |
| 实例详情有「弹性公网IP」一栏 | 该栏为空 |
| 能 SSH、能浏览器访问 | **这台机器彻底上不了公网了** |

**这一步的代价要说清楚**：因为前面做的是「固定公网 IP 转 EIP」，原 IP 已经**不可逆地**变成了 EIP，现在把它释放，等于把整台机器唯一的公网入口拿掉了。之后：

- `ssh root@101.37.236.43` → **直接失败**（连 TCP 都建不起来，不是密码错）
- 浏览器打开 `101.37.236.43` → 打不开
- 唯一还能进的通道是控制台的 **Workbench**（走云助手内网通道，不需要公网 IP）

要恢复公网访问，两条路：① 重新申请一个 EIP 绑上去（IP 会变）② 去实例「更改带宽」重新分配一个固定公网 IP（也是新 IP）。**原 IP `101.37.236.43` 默认要不回来。**

#### 一个很多人不知道的补救：7 天内可以找回

官方文档明确写了「**找回已释放的公网 IP 地址**」——可以尝试找回本账号 **7 天内**释放的 EIP、ECS 固定公网 IP 或 CLB 固定公网 IP。路径：EIP 控制台 → 「**申请特定EIP**」→ 申请类型选「申请特定EIP」→ 填历史 IP `101.37.236.43`。

但不是保证的：*"如果要申请的历史公网 IP 地址已被分配给其他账号使用、被安全风控锁住或被回收，则无法申请成功。"* 所以这条是**补救手段，不是常规操作**——生产环境里 IP 不能拿来做实验。

#### 释放后为什么还会收到账单

官方原文：**"释放 EIP 后，EIP 停止计费，但您可能还会收到 EIP 的账单。"** 原因是出账周期滞后：

| 计费方式 | 出账周期 | 释放后什么时候还会来账单 |
|---|---|---|
| 按使用流量 | 每小时 | 10:30 释放 → 11:00 后收到 10:00–11:00 的流量费账单 |
| 按固定带宽 | 每天 | 1 号释放 → 2 号零点后收到 1 号整天的带宽费账单 |

这和 Day2 学过的「按量付费约 3 小时出账延迟、释放后 24 小时内仍可能出新账单」是同一个机制，只是 EIP 的周期是小时级。**看到释放后还有账单，别以为没释放干净。**

#### 释放前必须先解绑，这是约束不是建议

官方要求：释放前要先解除依赖——从共享带宽移出、解除与云资源的绑定、移除 NAT 网关的 SNAT/DNAT 条目。这次是先在实例详情把 EIP 解绑、再回 EIP 列表释放的，顺序正确。（此时 EIP 已离开 ECS，**从解绑那一刻起开始按 0.02 元/小时收配置费**，虽然只有几分钟，机制要记清。）

#### 释放 EIP 最大的真实风险：DNS 记录

官方原文明写：

> "释放 EIP 后，已指向该 EIP 的 DNS 解析记录不会自动更新或删除。若您的域名有 A 记录指向已释放的 EIP，该 IP 地址可能被重新分配给其他用户，导致业务流量被误转发至非预期目标。为避免数据泄露，需在释放 EIP 前后，更新所有指向该 EIP 的记录。"

翻译成人话：**你放掉的 IP 会被阿里云回收，然后可能分给下一个用户**；如果 A 记录还指着它，你的域名访问就跑到别人服务器上去了。这正是"云上 IP 不是你的、只是租的"最具体的例子——§2.9 和 §3.2（IaaS 没有所有权）在这里合成一件事。

这次没有域名（W2 已定"不买域名"），所以风险为零。但面试里这是个能问死人的点：*"你删了 EIP，用户说网站变成别的公司的页面了，为什么？"*

#### 两个没做的动作，说清为什么

- **删除保护**：按量付费 EIP 可以开"删除保护"防误释放，生产上必开。这次故意不开，因为就是要练释放。
- **找回**：这次也没试找回，因为 `101.37.236.43` 不需要。但如果哪天误删了生产 IP，7 天窗口就是救命的那根绳。


---

## 三、两个必须搞清楚的点

### 3.1 为什么 `Invalid cloud-config` 会骗到我

因为它在时间上是**第一条**警告，在因果上却是**最后一步**。cloud-init 的动作顺序是：

1. 读元数据里有没有 user-data → 有
2. 判断该不该执行 → **不该**（instance-id 没变）
3. 那这份东西怎么处理？→ 不知道，那就按 cloud-config 试试
4. 试失败 → 记警告
5. 放弃

**第 2 步的决策根本不出现在日志里**，只有第 4 步的失败被写下来。所以日志里最显眼的那个错误，往往是最不重要的那个。

判断"脚本到底有没有跑"，正确的入口只有一个：**`Up` 时间**。

| `Up` 时间 | 含义 |
|---|---|
| 10–15 秒 | cloud-init 只做了自己的常规动作，**没有脚本** |
| 30 秒以上（含 dnf/yum） | 它额外装了东西，**脚本在跑** |
| 1–2 分钟以上（含编译/大文件） | 脚本里干了不少活 |

### 3.2 「试用实例」和「正式购买」的能力差异

这是本次踩坑的**制度原因**，值得单独记：

| 能力 | 试用简化页 | 完整自定义购买页 |
|---|---|---|
| 地域 / 规格 / 镜像 / 系统盘 | ✅ 可选 | ✅ 可选 |
| VPC / 交换机 / 公网 IP / 带宽 | ❌ 建完后配 | ✅ 创建时配 |
| 安全组 | ❌ 建完后配 | ✅ 创建时配 |
| 高级选项 → 用户数据 | ❌ 建完后补填 | ✅ 创建时填 |
| 创建后是否自动启动 | **是，立即启动** | 可勾选 |

**影响**：整个 3 个月试用期，包括 W2 要开的第二台，都只能走简化入口。所以任何"创建时才能做"的实验（UserData、指定 VPC、指定安全组、绑 EIP、自定义数据），都只能**建完之后再配**，或者用命令行/API 补。

**真正能用完整购买页的时候**，是 9 周后用 300 元学生券买那台包年包月实例——那时创建页是全的。

---

## 四、踩的坑

| # | 现象 | 根因 | 怎么解决 |
|---|---|---|---|
| 1 | UserData 填了但没执行 | 机器已启动过一次，UserData 只在首次启动执行 | `cloud-init clean --logs --seed` + `reboot` |
| 2 | 日志里 `Invalid cloud-config` 误导方向 | 警告是"判定不执行后"的连带现象，不是原因 | 用 `Up` 时间判断，别只读警告 |
| 3 | 创建页找不到 UserData / VPC / 安全组 | 试用简化入口只提供 4 项 | 建完后补配；这属平台设计，非操作失误 |
| 4 | 事例创建后自动启动，没有"建好未启动"的空档 | 试用流程固定行为 | 只能事后补 + 强制重跑 |
| 5 | `systemctl enable` 后误以为端口已放 | `enable` 只管开机自启，不管当前状态，也不管防火墙规则 | 必须 `is-active` + `firewall-cmd --list-ports` 双确认 |

---

## 五、认知变化

| 我以为 | 实际 |
|---|---|
| UserData 像配置文件，填了就在，重启就读 | 它是一次性施工单，只认"首次启动"这个时刻 |
| 日志里有 `Invalid cloud-config` 说明脚本格式错了 | 那条警告是"判定不执行"之后的连带产物，格式根本没错 |
| `cloud-init clean` 要连日志一起清才有用 | `--seed` 才是关键，它清的是"是否首次"的判断依据 |
| 试用实例只是便宜，功能一样 | 简化创建页缺 VPC/安全组/UserData 三类入口，是能力裁剪 |
| `systemctl enable firewalld` 就等于防火墙生效了 | `enable` 只是开机自启；当前状态要看 `is-active`，规则要看 `--list-ports` |

---

## 六、自检清单

- [x] 能用一句话说清 UserData 什么时候执行、什么时候不执行
- [x] 能说出 cloud-init 判断"是否首次"的依据（instance-id）
- [x] 知道 `cloud-init clean --logs --seed` 三个参数各自的作用
- [x] 会用 `grep "Up " ... | tail -1` 从时间上判断脚本有没有跑
- [x] 元数据地址 `100.100.100.200` 能从机器内 curl 到
- [x] 知道 `Invalid cloud-config` 是结果不是原因
- [x] 能用浏览器端页面作为"脚本执行过"的第三方证据
- [x] 说清 `enable` 与 `start`、安全组与 firewalld 两组区别
- [x] 知道试用简化入口不提供哪些配置项
- [x] 元数据三个字段实取一次（instance-id / region-id / private-ipv4）
- [x] 把固定公网 IP 转成 EIP，并说清转换后"什么变了、什么没变"
- [x] 知道 EIP 转换不可逆、且节省停机后 IP 仍保留（这正是转它的理由）
- [ ] EIP 解绑 → 再绑回（**转换已完成，解绑实验还没做**，顺延到明天）
- [ ] 元数据加固模式（带 token）——顺延到明天

### 元数据三字段实取（2026-12-05 15:15 补做）

```text
[root@iZbp151dijoii856i4v15xZ ~]# curl -s http://100.100.100.200/latest/meta-data/instance-id; echo
i-bp151dijoii856i4v15x
[root@iZbp151dijoii856i4v15xZ ~]# curl -s http://100.100.100.200/latest/meta-data/region-id; echo
cn-hangzhou
[root@iZbp151dijoii856i4v15xZ ~]# curl -s http://100.100.100.200/latest/meta-data/private-ipv4; echo
172.25.98.206
```

三条输出各对应一个用途，不是随便挑的字段：

| 字段 | 拿到 | 能用来干什么 |
|---|---|---|
| `instance-id` | `i-bp151dijoii856i4v15x` | 写进告警/巡检脚本，让消息说清"是哪台机器出的事"；也用于云 API 反查 |
| `region-id` | `cn-hangzhou` | 脚本里做地域判断（例如"只在杭州地域装 CDN 测速工具"） |
| `private-ipv4` | `172.25.98.206` | 集群节点自注册、Prometheus 抓取目标、Nginx 日志里的 upstream 地址 |

两处细节值得记：

1. **`; echo` 不是多余的**。元数据接口返回的内容**末尾不带换行符**，不加它，下一个提示符会直接黏在值后面，看起来像 `cn-hangzhou[root@...]#`，让人误以为值里混进了字符。
2. **`region-id` 给的是 `cn-hangzhou`，不是中文"华东1（杭州）"**。控制台显示的是给人看的中文名，API 层用的是地域代号；同理 `zone-id` 才是可用区（带字母，如 `cn-hangzhou-j`），`region-id` 不带。脚本里判断地域必须用代号，不能用中文。

**还差的**：加固模式（带 token 访问）还没做——见 §七 第 1 条。普通模式和加固模式的差别是"谁能访问元数据"，是面试里能拉开差距的点。


---

## 七、下一步

1. ~~补做元数据实践：三个字段各取一次~~（2026-12-05 已完成，输出见 §六 末尾），**剩下加固模式（带 token）没做**
2. ~~EIP：转换 → 解绑 → 释放~~（2026-12-05 全部完成，见 §2.8 / §2.9）。**代价是这台机器现在没有公网 IP 了**，下次要 SSH 得先重新绑一个 EIP 或改带宽重新分配公网 IP（IP 会变，原来的 `101.37.236.43` 要不回来，除非用「申请特定EIP」在 7 天内尝试找回）
3. `dnf upgrade-minimal --security` 打那 3 个安全补丁 —— **注意现在没公网 IP，得先用 Workbench 进，或者先绑回 EIP**
4. `tail -f /var/log/nginx/access.log` 看实时日志（配合 W1-6 综合演练）

---

> **写给自己的一句话**：今天最值钱的不是"脚本跑通了"，是"我先猜错了两次，第三次才靠一个数字定位到根因"。面试时讲后面这个版本，比讲"我配好了 UserData"有说服力得多。
