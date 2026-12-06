#!/bin/bash
# ============================================================
# W1 UserData 脚本：开机自动装 nginx，并放一个带实例信息的首页
# 用法：写完后在 ECS 控制台「全部操作 → 实例属性 → 设置用户数据」粘贴
#      然后：sudo cloud-init clean --logs --seed && sudo reboot
#      验证：grep "Up " /var/log/cloud-init-output.log | tail -1
# ============================================================

# —— 第一步：等网络就绪 ————————————————
# 机器刚起来时网卡/DNS 可能还没好，直接 dnf 会失败，所以先探测元数据服务
for i in $(seq 1 12); do
    if curl -s -m 2 -o /dev/null http://100.100.100.200/latest/meta-data/instance-id; then
        echo "[userdata] network ready after ${i} tries"
        break
    fi
    echo "[userdata] waiting for network... ${i}/12"
    sleep 5
done

# —— 第二步：装 nginx ————————————————
dnf install -y nginx

# —— 第三步：启动并设开机自启 ——————————
# enable --now = enable + start，一条命令干两件事
systemctl enable --now nginx

# —— 第四步：机器内防火墙放行 80 ————————
# --permanent 只写磁盘不生效，必须再 --reload 读进内存
firewall-cmd --add-port=80/tcp --permanent
firewall-cmd --reload

# —— 第五步：写自定义首页 ————————————
# 从元数据服务取实例ID，让页面上能看出来"这台是哪台"
INSTANCE_ID=$(curl -s http://100.100.100.200/latest/meta-data/instance-id)

cat > /usr/share/nginx/html/index.html <<EOF
<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>UserData OK</title></head>
<body>
<h1>Deployed by UserData</h1>
<p>Instance: ${INSTANCE_ID}</p>
<p>Time: $(date)</p>
</body>
</html>
EOF

# —— 第六步：自检 ————————————————
systemctl is-active nginx
curl -sI http://127.0.0.1 | head -1
echo "[userdata] 全部完成"
