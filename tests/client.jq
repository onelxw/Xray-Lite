# 用稳定版的扁平 settings 语法构造本机验收客户端，不输出到终端。
(.users[]|select(.name==$name)) as $u |
.nodes[]|select(.kind==$kind)|
{
  log:{access:"none",loglevel:"error"},
  inbounds:[{listen:"127.0.0.1",port:25108,protocol:"socks",settings:{auth:"noauth",udp:false}}],
  outbounds:[{
    protocol:"vless",
    settings:{
      address:$address,port:.port,id:($u.override[.kind]//$u.uuid),encryption:"none",
      flow:(if .kind=="vision" then "xtls-rprx-vision" else "" end)
    },
    streamSettings:({
      network:(if .kind=="vision" then "raw" else "xhttp" end),
      security:"reality",
      realitySettings:{serverName:.sni,fingerprint:.fp,password:.public,shortId:.sid}
    } + if .kind=="xhttp" then {xhttpSettings:{mode,path}} else {} end)
  }]
}
