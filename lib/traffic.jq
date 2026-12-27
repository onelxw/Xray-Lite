# 成功的空消息 {} 意味着没有注册任何计数器。零值的 value 可能被省略。
def counters:
  if length!=1 or (.[0]|type)!="object" then error("invalid reply")
  elif .[0]=={} then {}
  else .[0].stat |
    if type!="array" then error("invalid stat") else
      reduce .[] as $s ({};
        if ($s.name|type)!="string" or has($s.name) then error("invalid counter")
        else ($s|if has("value") then .value else 0 end) as $raw |
          if ($raw|tostring|test("^[0-9]+$")) then .[$s.name]=($raw|tonumber) else error("invalid bytes") end
        end)
    end
  end;
($response|counters) as $c | . as $db |
[.users[]|select($user=="" or .name==$user)|. as $u|
  $db.nodes[]|select($kind=="" or .kind==$kind)|
  ("user>>>"+$u.id+"-"+.kind+">>>traffic>>>") as $key |
  {user:$u.name,kind:.kind,
   up:($c[$key+"uplink"]//0),down:($c[$key+"downlink"]//0),
   keys:([$key+"uplink",$key+"downlink"]|map(select(. as $k|$c|has($k))))}]
