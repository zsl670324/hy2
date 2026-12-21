<?php
// huxiao 私有网盘 - 单文件 PHP
session_start();
$BASE = dirname(__DIR__);
$FILES = $BASE . '/files';
$HASH_FILE = $BASE . '/pass.hash';
if (!is_dir($FILES)) mkdir($FILES, 0755, true);
$PASS_HASH = trim(@file_get_contents($HASH_FILE));

function authed() { return !empty($_SESSION['ok']); }
function safe_name($n) { $n = basename($n); return preg_replace('/[\/\\\\\0]/', '_', $n); }
function human($b) { $u=['B','KB','MB','GB','TB']; $i=0; while($b>=1024 && $i<4){$b/=1024;$i++;} return round($b, $i?1:0).' '.$u[$i]; }
function dir_size($d){ $s=0; foreach(scandir($d) as $f){ if($f[0]==='.')continue; $p="$d/$f"; $s+= is_dir($p)?dir_size($p):filesize($p);} return $s; }

// App API: 登录 / 文件列表（JSON）
if (isset($_GET['api'])) {
    header('Content-Type: application/json');
    if ($_GET['api'] === 'login') {
        if ($PASS_HASH && password_verify($_POST['password'] ?? '', $PASS_HASH)) {
            $_SESSION['ok'] = true; echo json_encode(['ok' => true]);
        } else { http_response_code(401); echo json_encode(['error' => '密码错误']); }
        exit;
    }
    if (!authed()) { http_response_code(401); echo json_encode(['error' => '未登录']); exit; }
    if ($_GET['api'] === 'list') {
        $shares = load_shares($BASE . '/shares.json');
        $shared = array_values($shares);
        $out = [];
        foreach (scandir($FILES) as $f) {
            if ($f[0] === '.') continue;
            $p = "$FILES/$f"; if (!is_file($p)) continue;
            $out[] = ['name' => $f, 'size' => filesize($p), 'time' => filemtime($p), 'shared' => in_array($f, $shared)];
        }
        usort($out, fn($a,$b) => $b['time'] - $a['time']);
        echo json_encode(['files' => $out, 'used' => dir_size($FILES)]);
        exit;
    }
}
// 登录/退出
if (isset($_POST['login'])) {
    if ($PASS_HASH && password_verify($_POST['password'] ?? '', $PASS_HASH)) {
        $_SESSION['ok'] = true; header('Location: ./'); exit;
    }
    $err = '密码错误';
}
if (isset($_GET['logout'])) { session_destroy(); header('Location: ./'); exit; }

// 分享链接（免登录下载）
$SHARES_FILE = $BASE . '/shares.json';
function load_shares($f) { return json_decode(@file_get_contents($f), true) ?: []; }
if (isset($_GET['share'])) {
    $shares = load_shares($SHARES_FILE);
    $tok = $_GET['share'];
    if (isset($shares[$tok])) {
        $_GET['dl'] = $shares[$tok]; $share_dl = true; // 仅本次下载，不授予登录
    } else { http_response_code(404); exit('分享链接无效或已取消'); }
}

if (authed() || !empty($share_dl)) {
    // 下载（支持 Range 断点续传）
    if (isset($_GET['dl'])) {
        $f = $FILES . '/' . safe_name($_GET['dl']);
        if (!is_file($f)) { http_response_code(404); exit('文件不存在'); }
        $size = filesize($f); $start = 0; $end = $size - 1;
        if (isset($_SERVER['HTTP_RANGE']) && preg_match('/bytes=(\d*)-(\d*)/', $_SERVER['HTTP_RANGE'], $m)) {
            if ($m[1] !== '') $start = (int)$m[1];
            if ($m[2] !== '') $end = min((int)$m[2], $size - 1);
            if ($start > $end) { http_response_code(416); header("Content-Range: bytes */$size"); exit; }
            http_response_code(206);
            header("Content-Range: bytes $start-$end/$size");
        }
        header('Accept-Ranges: bytes');
        header('Content-Type: application/octet-stream');
        header('Content-Length: ' . ($end - $start + 1));
        header('Content-Disposition: attachment; filename*=UTF-8\'\'' . rawurlencode(basename($f)));
        $fp = fopen($f, 'rb'); fseek($fp, $start); $left = $end - $start + 1;
        while ($left > 0 && !feof($fp)) { $buf = fread($fp, min(1048576, $left)); echo $buf; flush(); $left -= strlen($buf); }
        fclose($fp); exit;
    }
    // 生成/取消分享链接
    if (isset($_POST['share_new']) && authed()) {
        $shares = load_shares($SHARES_FILE);
        $name = safe_name($_POST['share_new']);
        $tok = array_search($name, $shares, true);
        if (!$tok) { $tok = bin2hex(random_bytes(12)); $shares[$tok] = $name; file_put_contents($SHARES_FILE, json_encode($shares)); }
        header('Content-Type: application/json');
        $proto = (!empty($_SERVER['HTTPS']) || ($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https') ? 'https' : 'http';
        echo json_encode(['url' => $proto . '://' . $_SERVER['HTTP_HOST'] . strtok($_SERVER['REQUEST_URI'], '?') . '?share=' . $tok]);
        exit;
    }
    if (isset($_POST['share_del']) && authed()) {
        $shares = load_shares($SHARES_FILE);
        $tok = array_search(safe_name($_POST['share_del']), $shares, true);
        if ($tok) { unset($shares[$tok]); file_put_contents($SHARES_FILE, json_encode($shares)); }
        header('Location: ./'); exit;
    }
    // 分片上传（不限大小，可断点续传）
    $CHUNKS = $BASE . '/chunks';
    if (!is_dir($CHUNKS)) mkdir($CHUNKS, 0755, true);
    if (isset($_GET['action'])) {
        header('Content-Type: application/json');
        $id = preg_replace('/[^a-zA-Z0-9_-]/', '', $_REQUEST['id'] ?? '');
        $dir = "$CHUNKS/$id";
        if ($_GET['action'] === 'status') {
            $have = [];
            if ($id && is_dir($dir)) foreach (scandir($dir) as $c) if (is_numeric($c)) $have[] = (int)$c;
            echo json_encode(['have' => $have]); exit;
        }
        if ($_GET['action'] === 'chunk' && !empty($_FILES['chunk'])) {
            if (!is_dir($dir)) mkdir($dir, 0755, true);
            $idx = (int)($_POST['index'] ?? 0);
            move_uploaded_file($_FILES['chunk']['tmp_name'], "$dir/$idx");
            echo json_encode(['ok' => $idx]); exit;
        }
        if ($_GET['action'] === 'complete') {
            $name = safe_name($_POST['name'] ?? 'file');
            $total = (int)($_POST['total'] ?? 0);
            $dest = "$FILES/$name";
            if (file_exists($dest)) $dest = $FILES . '/' . pathinfo($name, PATHINFO_FILENAME) . '-' . date('His') . '.' . pathinfo($name, PATHINFO_EXTENSION);
            $out = fopen($dest, 'wb');
            for ($i = 0; $i < $total; $i++) {
                if (!is_file("$dir/$i")) { fclose($out); unlink($dest); echo json_encode(['error' => "missing $i"]); exit; }
                fwrite($out, file_get_contents("$dir/$i")); unlink("$dir/$i");
            }
            fclose($out); @rmdir($dir);
            echo json_encode(['ok' => basename($dest), 'size' => filesize($dest)]); exit;
        }
    }
    // 修改密码
    if (isset($_POST['chgpass'])) {
        $cur = $_POST['cur'] ?? ''; $new = $_POST['new'] ?? ''; $new2 = $_POST['new2'] ?? '';
        if (!password_verify($cur, $PASS_HASH)) $msg = '当前密码错误';
        elseif (strlen($new) < 6) $msg = '新密码至少 6 位';
        elseif ($new !== $new2) $msg = '两次新密码不一致';
        elseif (file_put_contents($HASH_FILE, password_hash($new, PASSWORD_DEFAULT)) !== false) $msg = '密码已修改，下次登录用新密码';
        else $msg = '保存失败';
    }
    // 重命名
    if (isset($_POST['rename_old']) && authed()) {
        $old = $FILES . '/' . safe_name($_POST['rename_old']);
        $newName = safe_name($_POST['rename_new'] ?? '');
        header('Content-Type: application/json');
        if (!is_file($old)) { http_response_code(404); echo json_encode(['error'=>'文件不存在']); exit; }
        if ($newName === '' || file_exists("$FILES/$newName")) { http_response_code(409); echo json_encode(['error'=>'新文件名无效或已存在']); exit; }
        rename($old, "$FILES/$newName");
        $shares = load_shares($SHARES_FILE);
        foreach ($shares as $tok => $n) if ($n === basename($old)) $shares[$tok] = $newName;
        file_put_contents($SHARES_FILE, json_encode($shares));
        echo json_encode(['ok' => $newName]); exit;
    }
    // 删除
    if (isset($_POST['del'])) {
        $f = $FILES . '/' . safe_name($_POST['del']);
        if (is_file($f)) unlink($f);
        header('Location: ./'); exit;
    }
}
$list = [];
$shared_names = authed() ? array_values(load_shares($SHARES_FILE)) : [];
if (authed()) {
    foreach (scandir($FILES) as $f) {
        if ($f[0] === '.') continue;
        $p = "$FILES/$f"; if (!is_file($p)) continue;
        $list[] = ['name'=>$f,'size'=>filesize($p),'time'=>filemtime($p)];
    }
    usort($list, fn($a,$b)=>$b['time']-$a['time']);
}
$used = authed() ? dir_size($FILES) : 0;
?>
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>虎啸网盘</title>
<style>
*{box-sizing:border-box;margin:0;padding:0}
:root{--bg:#eef2ff;--card:rgba(255,255,255,.72);--text:#17203a;--muted:#68738f;--accent:#4f6df5;--accent2:#9b5cf6;--border:rgba(90,110,180,.18)}
@media(prefers-color-scheme:dark){:root{--bg:#0d1120;--card:rgba(28,34,58,.78);--text:#eef1ff;--muted:#9aa5c4;--border:rgba(150,165,220,.18)}}
body{font-family:system-ui,-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;background:radial-gradient(900px 500px at 15% -5%,#b9c8ff88,transparent),radial-gradient(800px 500px at 95% 10%,#e3b8ff66,transparent),var(--bg);color:var(--text);min-height:100vh;padding:28px 16px 60px}
.wrap{max-width:880px;margin:0 auto}
h1{font-size:34px;font-weight:800;background:linear-gradient(90deg,var(--accent),var(--accent2));-webkit-background-clip:text;background-clip:text;color:transparent}
.sub{color:var(--muted);margin:6px 0 22px;font-size:14px}
.card{background:var(--card);backdrop-filter:blur(16px);border:1px solid var(--border);border-radius:26px;padding:22px;box-shadow:0 14px 40px rgba(60,80,160,.12)}
.login{max-width:380px;margin:12vh auto}
input[type=password]{width:100%;padding:14px 18px;border-radius:999px;border:1px solid var(--border);background:transparent;color:var(--text);font-size:16px;outline:none;margin:14px 0}
.btn{display:inline-block;border:0;cursor:pointer;padding:12px 22px;border-radius:999px;background:linear-gradient(90deg,var(--accent),var(--accent2));color:#fff;font-size:15px;font-weight:600}
.btn:active{transform:scale(.97)}
.err{color:#e5484d;font-size:14px}
.drop{border:2px dashed var(--border);border-radius:22px;padding:30px;text-align:center;color:var(--muted);cursor:pointer;transition:.2s;margin-bottom:20px}
.drop.over{border-color:var(--accent);background:rgba(79,109,245,.08);color:var(--text)}
table{width:100%;border-collapse:collapse;font-size:14px}
td,th{padding:12px 8px;border-bottom:1px solid var(--border);text-align:left;word-break:break-all}
th{color:var(--muted);font-weight:600}
a{color:var(--accent);text-decoration:none;font-weight:600}
.del{background:none;border:0;color:#e5484d;cursor:pointer;font-size:14px}
.top{display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:10px}
#prog{display:none;height:8px;border-radius:99px;background:var(--border);overflow:hidden;margin-bottom:16px}
#bar{height:100%;width:0;background:linear-gradient(90deg,var(--accent),var(--accent2));transition:width .2s}
.empty{text-align:center;color:var(--muted);padding:34px 0}
</style></head><body><div class="wrap">
<?php if (!authed()): ?>
<div class="card login"><h1>☁️ 虎啸网盘</h1><p class="sub">私有网盘，请输入密码</p>
<?php if (!empty($err)) echo '<p class="err">'.htmlspecialchars($err).'</p>'; ?>
<form method="post"><input type="password" name="password" placeholder="密码" autofocus autocomplete="current-password">
<button class="btn" name="login" value="1" style="width:100%">登录</button></form>
<p style="text-align:center;margin-top:18px"><a href="https://raw.githubusercontent.com/zsl670324/hy2/main/huxiao-netdisk.apk" download>📱 下载安卓 App（虎啸网盘）</a></p>
</div>
<?php else: ?>
<div class="top"><div><h1>☁️ 虎啸网盘</h1><p class="sub">已用 <?=human($used)?> · <?=count($list)?> 个文件 · Altare 波特兰</p></div>
<span><a href="#" onclick="document.getElementById('chg').style.display='block';return false">修改密码</a> · <a href="?logout=1">退出</a></span></div>
<?php if (!empty($msg)) echo '<p class="sub" style="color:var(--accent)">'.htmlspecialchars($msg).'</p>'; ?>
<div class="card" id="chg" style="display:none;margin-bottom:20px">
<form method="post">
<input type="password" name="cur" placeholder="当前密码" autocomplete="current-password" required>
<input type="password" name="new" placeholder="新密码（至少 6 位）" autocomplete="new-password" required>
<input type="password" name="new2" placeholder="再输入一次新密码" autocomplete="new-password" required>
<button class="btn" name="chgpass" value="1">确认修改</button>
<button class="btn" type="button" style="background:none;color:var(--muted)" onclick="document.getElementById('chg').style.display='none'">取消</button>
</form></div>
<div class="card">
<div style="display:flex;gap:10px;flex-wrap:wrap;margin-bottom:16px">
<input id="search" placeholder="搜索文件名或扩展名" style="flex:1;min-width:180px;padding:12px 18px;border-radius:999px;border:1px solid var(--border);background:transparent;color:var(--text);outline:none">
<select id="cat" style="padding:12px;border-radius:999px;border:1px solid var(--border);background:transparent;color:var(--text)">
<option value="">全部</option><option value="img">图片</option><option value="video">视频</option><option value="doc">文档</option><option value="zip">压缩包</option><option value="audio">音频</option><option value="other">其他</option></select>
<select id="sort" style="padding:12px;border-radius:999px;border:1px solid var(--border);background:transparent;color:var(--text)">
<option value="time-desc">时间：最新</option><option value="time-asc">时间：最早</option><option value="name-asc">名称升序</option><option value="name-desc">名称降序</option><option value="size-desc">大小：大到小</option><option value="size-asc">大小：小到大</option></select>
</div>
<div class="drop" id="drop">点击选择文件，或拖到这里上传（不限大小，支持断点续传）</div>
<p class="sub" id="upstat"></p>
<input type="file" id="picker" multiple hidden>
<div id="prog"><div id="bar"></div></div>
<?php if (!$list): ?><div class="empty">暂无文件，上传第一个吧</div><?php else: ?>
<table><tr><th>文件名</th><th>大小</th><th>时间</th><th></th></tr>
<?php foreach ($list as $f): ?><tr data-name="<?=htmlspecialchars(strtolower($f['name']))?>" data-size="<?=$f['size']?>" data-time="<?=$f['time']?>">
<td><a href="?dl=<?=urlencode($f['name'])?>"><?=htmlspecialchars($f['name'])?></a></td>
<td><?=human($f['size'])?></td><td><?=date('Y-m-d H:i',$f['time'])?></td>
<td style="white-space:nowrap"><button class="del" style="color:var(--accent)" onclick="renameFile('<?=htmlspecialchars(addslashes($f['name']))?>')">重命名</button>
<button class="del" style="color:var(--accent)" onclick="shareFile('<?=htmlspecialchars(addslashes($f['name']))?>')">分享</button>
<?php if (in_array($f['name'], $shared_names)): ?><form method="post" style="display:inline" onsubmit="return confirm('取消这个文件的分享链接？')"><button class="del" name="share_del" value="<?=htmlspecialchars($f['name'])?>">取消分享</button></form><?php endif; ?>
<form method="post" style="display:inline" onsubmit="return confirm('删除这个文件？')"><button class="del" name="del" value="<?=htmlspecialchars($f['name'])?>">删除</button></form></td>
</tr><?php endforeach; ?></table><?php endif; ?>
</div>
<script>
const drop=document.getElementById('drop'),picker=document.getElementById('picker');
function fileCat(n){const e=n.split('.').pop().toLowerCase();
 if(['jpg','jpeg','png','gif','webp','bmp'].includes(e))return'img';
 if(['mp4','mkv','mov','avi','webm'].includes(e))return'video';
 if(['pdf','doc','docx','xls','xlsx','ppt','pptx','txt','md'].includes(e))return'doc';
 if(['zip','rar','7z','tar','gz'].includes(e))return'zip';
 if(['mp3','flac','wav','m4a'].includes(e))return'audio';return'other';}
function applyFilter(){
 const q=(document.getElementById('search')?.value||'').toLowerCase();
 const cat=document.getElementById('cat')?.value||'';
 const sort=document.getElementById('sort')?.value||'time-desc';
 const table=document.querySelector('table'); if(!table)return;
 const rows=[...table.querySelectorAll('tr[data-name]')];
 rows.forEach(r=>{r.style.display=(!q||r.dataset.name.includes(q))&&(!cat||fileCat(r.dataset.name)===cat)?'':'none';});
 rows.sort((a,b)=>{
  if(sort==='name-asc')return a.dataset.name.localeCompare(b.dataset.name);
  if(sort==='name-desc')return b.dataset.name.localeCompare(a.dataset.name);
  if(sort==='size-desc')return b.dataset.size-a.dataset.size;
  if(sort==='size-asc')return a.dataset.size-b.dataset.size;
  if(sort==='time-asc')return a.dataset.time-b.dataset.time;
  return b.dataset.time-a.dataset.time;});
 rows.forEach(r=>table.appendChild(r));
}
['search','cat','sort'].forEach(id=>document.getElementById(id)?.addEventListener('input',applyFilter));
async function renameFile(oldName){
 const nn=prompt('新文件名',oldName); if(!nn||nn===oldName)return;
 const fd=new FormData();fd.append('rename_old',oldName);fd.append('rename_new',nn);
 const r=await fetch('./',{method:'POST',body:fd});
 if(r.ok)location.reload(); else alert('重命名失败');
}
drop.onclick=()=>picker.click();
picker.onchange=()=>upload(picker.files);
['dragover','dragleave','drop'].forEach(e=>drop.addEventListener(e,ev=>{ev.preventDefault();drop.classList.toggle('over',e==='dragover');if(e==='drop')upload(ev.dataTransfer.files);}));
async function shareFile(name){
  const fd=new FormData();fd.append('share_new',name);
  const r=await fetch('./',{method:'POST',body:fd});
  const j=await r.json();
  try{await navigator.clipboard.writeText(j.url);alert('分享链接已复制：\n'+j.url);}
  catch(e){prompt('复制分享链接：',j.url);}
  setTimeout(()=>location.reload(),600);
}
const CHUNK=5*1024*1024;
async function upload(files){
  for(const f of files) await uploadOne(f);
  location.reload();
}
async function uploadOne(f){
  const prog=document.getElementById('prog'),bar=document.getElementById('bar'),stat=document.getElementById('upstat');
  prog.style.display='block';
  const id=(f.name+'-'+f.size+'-'+f.lastModified).replace(/[^a-zA-Z0-9_-]/g,'_').slice(0,120);
  const total=Math.max(1,Math.ceil(f.size/CHUNK));
  let have=new Set();
  try{const r=await fetch('./?action=status&id='+encodeURIComponent(id));have=new Set((await r.json()).have);}catch(e){}
  if(have.size)stat.textContent=f.name+'：续传，已传 '+have.size+'/'+total+' 片';
  for(let i=0;i<total;i++){
    if(have.has(i)){bar.style.width=((i+1)/total*100)+'%';continue;}
    let ok=false;
    for(let t=0;t<5&&!ok;t++){
      try{
        const fd=new FormData();fd.append('id',id);fd.append('index',i);
        fd.append('chunk',f.slice(i*CHUNK,(i+1)*CHUNK));
        const r=await fetch('./?action=chunk',{method:'POST',body:fd});
        ok=r.ok;
      }catch(e){await new Promise(s=>setTimeout(s,2000));}
    }
    if(!ok){stat.textContent=f.name+' 上传中断，重新选择同一文件可续传';throw new Error('chunk fail');}
    bar.style.width=((i+1)/total*100)+'%';
    stat.textContent=f.name+'：'+Math.round((i+1)/total*100)+'%';
  }
  const fd=new FormData();fd.append('id',id);fd.append('name',f.name);fd.append('total',total);
  const r=await fetch('./?action=complete',{method:'POST',body:fd});
  const j=await r.json();
  if(j.error){stat.textContent='合并失败：'+j.error;throw new Error(j.error);}
  stat.textContent=f.name+' 上传完成';
}
</script>
<?php endif; ?>
</div></body></html>
