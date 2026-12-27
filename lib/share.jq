# 每行只输出用户、协议和一个链接，二维码也读取同一个结果。
. as $db |
.users[] | select(.enabled and ($user=="" or .name==$user)) | . as $u |
$db.nodes[] | select(.enabled and $u.access[.kind] and ($kind=="" or .kind==$kind)) |
(if (.address|contains(":")) then "["+.address+"]" else .address end) as $host |
(if .kind=="vision" then "type=tcp&flow=xtls-rprx-vision"
 else "type=xhttp&path="+(.path|@uri)+"&mode="+.mode end) as $transport |
[$u.name,.kind,
 ("vless://"+($u.override[.kind]//$u.uuid)+"@"+$host+":"+(.port|tostring)
  +"?encryption=none&security=reality&"+$transport+"&sni="+(.sni|@uri)
  +"&fp="+.fp+"&pbk="+.public+"&sid="+.sid+"#"+(.name|@uri))] | @tsv
