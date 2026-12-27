# 只接受本版本声明的数据。绝不将备份中的任意对象合并到核心配置。
def exact($names): type=="object" and keys==($names|split(" ")|sort);
def flag: type=="boolean";
def port: type=="number" and floor==. and .>0 and .<=65535;
def text: type=="string" and length>0 and length<=256 and
    (test("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]")|not);
def key: text and test("^[A-Za-z0-9_-]{43}$");
def uuid: text and test("^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$");
def distinct: length==(unique|length);
def hosttext: text and test("^[A-Za-z0-9.:-]+$");
def node:
    exact("kind enabled name address port target names sni fp private public sid path mode")
    and (.kind=="vision" or .kind=="xhttp")
    and (.enabled|flag) and (.name|text) and (.address|hosttext) and (.port|port)
    and (.target|hosttext) and (.sni|hosttext) and (.names|type=="array" and length>0 and length<=32 and distinct and all(.[];hosttext))
    and (.sni as $s|.names|index($s)!=null)
    and (.fp|text and IN("chrome","firefox","safari","ios","android","edge","360","qq","random","randomized"))
    and (.private|key) and (.public|key)
    and (.sid|type=="string" and test("^([0-9a-fA-F]{2}){0,8}\\z"))
    and (if .kind=="vision" then .path==null and .mode==null else
        (.path|type=="string" and length<=512 and test("^/[-A-Za-z0-9._~!&'()*+,=:@/$]*\\z"))
        and (.mode|IN("auto","packet-up","stream-up","stream-one")) end);
def user:
    exact("id name enabled uuid access override")
    and (.id|text and test("^[a-f0-9]{16}$"))
    and (.name|text and length<=40 and test("^[\\p{L}\\p{N}_.][\\p{L}\\p{N}_.-]*$"))
    and (.enabled|flag) and (.uuid|uuid)
    and (.access|exact("vision xhttp") and all(.[]; flag))
    and (.override|exact("vision xhttp") and all(.[]; .==null or uuid));
length==1 and (.[0] |
    exact("schema stats nodes users") and .schema==1
    and (.stats|exact("enabled port") and (.enabled|flag) and (.port|port))
    and (.nodes|type=="array" and length<=2 and all(.[];node))
    and ([.nodes[].kind]|distinct)
    and ([.nodes[].port,.stats.port]|distinct)
    and (.users|type=="array" and all(.[];user))
    and ([.users[].id]|distinct) and ([.users[].name]|distinct)
    and ([.users[]|[.uuid,.override[]]|map(select(.!=null))|unique[]]|distinct)
)
