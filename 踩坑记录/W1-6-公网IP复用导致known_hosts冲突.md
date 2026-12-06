# W1-6 释放实例后公网 IP 被回收复用，SSH 报主机密钥冲突

| 项 | 内容 |
|---|---|
| 编号 | W1-6c（第 1 周 · 第 6 天） |
| 日期 | 2026-12-06 |
| 阶段 | W1 综合演练 |
| 严重度 | 中（挡住登录，且容易误判成"被攻击"） |
| 耗时 | 约 5 分钟 |
| 涉及产品 | ECS / EIP / OpenSSH |
| 状态 | 已解决 |

---

## 一、现象

释放旧实例、重新开了一台，`ssh -i` 连上去，终端直接刷出一大段红字，连接被拒绝：

```text
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
Someone could be eavesdropping on you right now (man-in-the-middle attack)!
It is also possible that a host key has just been changed.
The fingerprint for the ECDSA key sent by the remote host is
SHA256:xIWWwgG0dSDA7SPZEPMzH/4TpR//BULydm6wyFCui70.
Please contact your system administrator.
Add correct host key in C:\\Users\\g2894/.ssh/known_hosts to get rid of this message.
Offending ECDSA key in C:\\Users\\g2894/.ssh/known_hosts:9
Host key for 8.136.217.225 has changed and you have requested strict checking.
Host key verification failed.
```

关键信息两处：

- `Host key for 8.136.217.225 has changed` —— 同一个 IP，主机密钥变了
- `Offending ECDSA key in ...known_hosts:9` —— 冲突记录在第 9 行

---

## 二、根因

**阿里云把 `8.136.217.225` 回收后又分配给了我。**

这个 IP 是 W1-3 那个老实例用过的。老实例释放后，地址回到公共池，新开的实例恰好又分到了同一个地址。

而 SSH 的身份验证机制是：**首次连接时记住对方的主机公钥指纹，写进 `~/.ssh/known_hosts`；以后同一个 IP 再连，必须出示同一把钥匙。**

新实例是全新安装的系统，主机密钥（`/etc/ssh/ssh_host_ecdsa_key` 等）是重新生成的——**跟老实例的完全无关**。所以：

```
known_hosts 里记的：8.136.217.225 → 老实例的 pubkey
新实例出示的    ：8.136.217.225 → 新实例的 pubkey
→ 不匹配 → 报警并拒绝连接
```

这个检查是 SSH 的**核心安全机制**，不是障碍。它防的正是中间人攻击：如果有人在网络路径上冒充你的服务器，它拿不出你记录过的那把钥匙。

所以在云上，**IP 复用会让这条保护机制频繁误报**——这是云的常态，不是异常。

### 为什么不是被攻击

三条独立证据：

1. **我自己刚释放了这个 IP**（控制台操作记录能对上）
2. **新实例 ID 是我刚创建的**，控制台可查
3. 报错里给的指纹是**新实例**的，不是陌生服务器的

只有当你**没做过** IP 变更，却收到这个警告时才需要警惕。

---

## 三、我试了什么

1. 第一反应是"是不是有人在中间人攻击我" → 看报错全文，`Host key for 8.136.217.225 has changed`，想起自己刚释放过这个 IP
2. 打开 `C:\Users\g2894\.ssh\known_hosts` 数了一下，**共 9 行**：

| 行 | IP | 密钥类型 |
|---|---|---|
| 1–3 | `192.168.38.136` | ed25519 / rsa / ecdsa |
| 4–6 | `192.168.100.10` | 同三种 |
| **7–9** | **`8.136.217.225`** | 同三种 |

报错点名的行 9 是 `ecdsa-sha2-nistp256`，base64 前缀 `AAAAE2VjZHNhLXNoYTIt` —— 与报错里的 "ECDSA key" 对上，确认定位准确。

3. 想直接用 `-o StrictHostKeyChecking=no` 绕过 → **放弃**，那等于把这层保护关掉，是错的做法

---

## 四、怎么解决的

一条命令：

```bash
ssh-keygen -R 8.136.217.225
```

输出会显示它删了哪几行、备份到哪：

```text
Host 8.136.217.225 found: line 7
Host 8.136.217.225 found: line 8
Host 8.136.217.225 found: line 9
/home/g2894/.ssh/known_hosts updated.
Original contents retained as /home/g2894/.ssh/known_hosts.old
```

三条一起清掉（因为同一个 IP 记了 ed25519/rsa/ecdsa 三种）。原文件备份在 `known_hosts.old`。

然后重新连接，会重新问一次：

```text
The authenticity of host '8.136.217.225' can't be established.
ECDSA key fingerprint is SHA256:xIWWwgG0dSDA7SPZEPMzH/4TpR//BULydm6wyFCui70.
Are you sure you want to continue connecting (yes/no/[fingerprint])?
```

**必须输入完整的 `yes`**（输 `y` 不算，会再问一遍）。这个指纹和报错里给的一致，可以放心接受。

---

## 五、结论（一句话）

> **云上 IP 是共享池，释放后会被别人（或你自己）重新拿到。
> 主机密钥冲突几乎总是"同一个 IP 换了机器"，用 `ssh-keygen -R <IP>` 清掉旧记录即可，
> 但清之前必须确认这次变更确实是自己的操作。**

---

## 六、认知变化

**我以为**：`known_hosts` 冲突 = 可能被攻击，要紧张。
**实际**：在云上这是**高频日常**。IP 是运营商的公共资源，虚拟机又都是全新安装、每次都生成新主机密钥。真正的判断依据不是"有没有报警"，而是**"这个 IP 的归属变更我是不是知情"**。

**我以为**：`-o StrictHostKeyChecking=no` 是"省事的写法"，可以常备。
**实际**：这行参数等于**把 SSH 唯一的一次身份验证关掉**。它能让报错消失，也能让中间人攻击完全无声地成功。生产环境写进 `~/.ssh/config` 是重大安全隐患，正确做法是 `ssh-keygen -R` 后重新接受指纹。

---

## 七、面试怎么用这条

**Q：SSH 报 `REMOTE HOST IDENTIFICATION HAS CHANGED` 怎么处理？**

> "这个报警是 SSH 防止中间人攻击的机制——它记住了你上次连的那台机器的主机公钥，这次出示的不一样就拒绝连接。
>
> 在云上最常见的原因是**公网 IP 被回收后重新分配**。我遇到过：释放了一台实例，新开的一台恰好分到同一个 IP，主机密钥是全新生成的，所以必然冲突。
>
> 处理方式是用 `ssh-keygen -R <IP>` 把旧记录清掉，重连时重新接受指纹。
>
> 但**关键不是怎么清，是怎么判断该不该清**。要先确认三件事：这个 IP 的变更是不是自己的操作、控制台里的实例 ID 对不对、报错给出的指纹和重连时提示的指纹是否一致。确认了才清。
>
> 绝对不能图省事用 `StrictHostKeyChecking=no`——那等于把这层验证彻底关掉，报警是没了，中间人攻击也变得无声无息。"

**加分点**：能说出"报警不是问题，判断归属才是问题"，说明你理解机制而不是背命令。

---

## 八、延伸：云上 IP 的三种形态

| 形态 | 停机（节省模式）后 | 释放实例后 | 能否换到别的机器 |
|---|---|---|---|
| 固定公网 IP（随实例分配） | **回收，下次启动是新 IP** | 回收 | 不能 |
| 弹性公网 IP（EIP） | **保留** | 保留（需先解绑） | **能**，解绑再绑到别处 |
| 只有私网 IP | 不变 | 回收 | — |

所以：
- **想 IP 固定 → 必须转成 EIP**（W1-5 做过这个操作，转换不可逆）
- **EIP 不绑资源也收费**（杭州约 0.02 元/小时，直接绑 ECS 时免配置费）
- **释放 EIP 后 7 天内可找回**（EIP 控制台 →「申请特定EIP」→ 填历史 IP），但不保证

`known_hosts` 冲突这件事，只要还在做「释放 → 重开」的实验循环，就会反复遇到。**把它当成正常流程的一部分，而不是事故。**
