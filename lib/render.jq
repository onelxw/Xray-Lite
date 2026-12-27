# 状态文件是唯一配置源。节点/用户的显示名只存在于管理端。
. as $db |
{
 log:{access:"none",loglevel:"warning"},
 inbounds:[
    .nodes[] | select(.enabled) | . as $n |
    {
      tag:("xl-"+.kind),listen:"::",port,protocol:"vless",
      settings:{
        decryption:"none",
        users:[$db.users[]|select(.enabled and .access[$n.kind])|
           {id:(.override[$n.kind]//.uuid),level:0,email:(.id+"-"+$n.kind),
            flow:(if $n.kind=="vision" then "xtls-rprx-vision" else "" end)}]
      },
      streamSettings:({
        network:(if .kind=="vision" then "raw" else "xhttp" end),
        security:"reality",
        realitySettings:{show:false,target,serverNames:.names,privateKey:.private,shortIds:[.sid]}
      } + if .kind=="xhttp" then {xhttpSettings:{path,mode}} else {} end)
    }
 ],
 outbounds:[{tag:"direct",protocol:"freedom"}]
} + if .stats.enabled then {
    stats:{},policy:{levels:{"0":{statsUserUplink:true,statsUserDownlink:true}}},
    api:{tag:"xl-stats",listen:("127.0.0.1:"+(.stats.port|tostring)),services:["StatsService"]}
} else {} end
