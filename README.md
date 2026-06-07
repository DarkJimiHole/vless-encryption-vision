# VLESS Encryption Vision

基于 Xray 的 VLESS Encryption + XTLS Vision 一键安装和管理脚本，适合在落地机部署，并通过中转机以内网方式访问。

脚本安装后使用 `enc` 打开中文交互菜单，可添加、修改、删除、查看节点，自动生成 VLESS 导入链接，也可以一键卸载 Xray 与脚本文件。

## 特性

* 支持安装 / 更新 Xray，并检测是否支持 VLESS Encryption
* 支持 VLESS Encryption 原生配置，不依赖 TLS 和 REALITY
* 支持 `mlkem768` 与 `x25519` 两种认证方式，默认 `mlkem768`
* 支持 `native`、`xorpub`、`random` 三种外观模式，默认 `random`
* 支持 `0rtt` / `1rtt`，默认 `0rtt`
* 支持开启或关闭 `xtls-rprx-vision`，默认开启
* 支持自定义监听地址、端口、Ticket 时长、日志级别
* 支持节点列表查看、导入链接获取、配置文件查看
* 卸载时清理 Xray、配置、日志、节点数据与 `enc` 命令

## 一键安装

```bash
bash <(curl -Ls https://raw.githubusercontent.com/DarkJimiHole/vless-encryption-vision/main/install.sh)
```

安装完成后，输入下面的命令打开管理菜单：

```bash
enc
```

## 默认参数

| 参数 | 默认值 |
| --- | --- |
| 认证方式 | `mlkem768` |
| 外观模式 | `random` |
| RTT | `0rtt` |
| Ticket | `600s` |
| Flow | `xtls-rprx-vision` |
| 日志级别 | `error` |
| 网络 | `raw` |
| 传输安全 | `none` |

添加节点时，除端口必须手动填写外，其余选项直接回车即可使用默认值。

## 菜单功能

```text
VLESS Encryption 管理脚本

[1] 安装 / 更新
[2] 添加节点
[3] 修改节点
[4] 删除节点
[5] 节点列表
[6] 获取导入链接
[7] 查看配置文件
[8] 卸载
[0] 退出
```

## 文件路径

```text
xray:   /usr/local/bin/xray
config: /usr/local/etc/xray/config.json
data:   /usr/local/etc/xray/enc-nodes.json
log:    /var/log/xray/error.log
cmd:    /usr/local/bin/enc
```

## 卸载

打开菜单后选择 `卸载`，直接回车确认。

脚本会停止并禁用 `xray.service`，然后删除 Xray 程序、配置、日志、节点数据和 `/usr/local/bin/enc`。

## 说明

* 本脚本面向 Linux VPS，需要 root 权限运行。
* 监听地址默认使用服务器公网 IP。如果只希望中转机访问，请填写落地机上能被中转机访问的内网地址。
* 本项目不配置 TLS / REALITY，客户端也应使用 `security=none`。
* VLESS Encryption 仍属于较新的 Xray 功能，请使用支持该功能的客户端内核。

## 参考

* [XTLS/Xray-core PR #5067](https://github.com/XTLS/Xray-core/pull/5067)
* [XTLS/Xray-install](https://github.com/XTLS/Xray-install)
