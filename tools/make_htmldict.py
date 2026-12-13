"""Builds osimage/system/dict/html.z - the HTML / CSS / JavaScript dictionary used by the Editor for website files.
    python tools/make_htmldict.py
Line types (zlib-compressed text):
    T|name|description|void(0/1)|template        an HTML tag      (template optional; $0 marks where the cursor goes)
    A|name|tags|bool(0/1)|values                 an attribute     (tags: * or comma list; values: comma list)
    E|name|character                             an HTML entity
    C|property                                   a CSS property
    P|category|trigger|title|template            a phrase / snippet for the Insert tool and Auto Complete
In templates: \\n = new line, $0 = cursor, %{Label|default@image} = something the Insert tool asks for.
"""
import os, zlib

TAGS = """div|Block container|0
p|Paragraph|0
a|Link|0|<a href='%{Web address or page|#}'>$0</a>
img|Image|1|<img src='$0' alt=''>
span|Inline container|0
h1|Heading 1|0
h2|Heading 2|0
h3|Heading 3|0
ul|Bullet list|0|<ul>\\n    <li>$0</li>\\n</ul>
ol|Numbered list|0|<ol>\\n    <li>$0</li>\\n</ol>
li|List item|0
br|Line break|1
button|Button|0|<button type='button'>$0</button>
input|Input box|1|<input type='$0' name=''>
form|Form|0|<form action='$0' method='post'>\\n    \\n</form>
label|Form label|0
table|Table|0|<table>\\n    <tr>\\n        <th>$0</th>\\n    </tr>\\n</table>
tr|Table row|0
td|Table cell|0
th|Table heading cell|0
nav|Navigation|0
header|Header|0
footer|Footer|0
main|Main content|0
section|Section|0
article|Article|0
aside|Side content|0
script|JavaScript|0|<script src='$0'></script>
style|CSS styles|0|<style>\\n    $0\\n</style>
link|Linked file (CSS, icon)|1|<link rel='stylesheet' href='$0'>
meta|Page information|1|<meta name='$0' content=''>
title|Page title|0
head|Page head|0
body|Page body|0
html|Page root|0|<html lang='en'>\\n$0\\n</html>
hr|Horizontal line|1
strong|Bold (important)|0
em|Italic (emphasis)|0
b|Bold|0
i|Italic|0
u|Underline|0
small|Small text|0
code|Code|0
pre|Preformatted text|0
blockquote|Quotation block|0
textarea|Multi-line input|0|<textarea name='$0' rows='4'></textarea>
select|Drop-down list|0|<select name='$0'>\\n    <option value=''></option>\\n</select>
option|Drop-down item|0
video|Video|0|<video src='$0' controls></video>
audio|Audio|0|<audio src='$0' controls></audio>
source|Media source|1
iframe|Embedded page|0|<iframe src='$0'></iframe>
canvas|Drawing area|0|<canvas id='$0' width='400' height='300'></canvas>
svg|Vector graphic|0
figure|Figure|0
figcaption|Figure caption|0
picture|Picture (several sources)|0
details|Show / hide section|0|<details>\\n    <summary>$0</summary>\\n</details>
summary|Details heading|0
dialog|Dialog box|0
fieldset|Group of form fields|0
legend|Fieldset title|0
caption|Table caption|0
thead|Table head|0
tbody|Table body|0
tfoot|Table foot|0
col|Table column|1
colgroup|Column group|0
dl|Description list|0
dt|Description term|0
dd|Description detail|0
h4|Heading 4|0
h5|Heading 5|0
h6|Heading 6|0
abbr|Abbreviation|0
address|Contact address|0
cite|Citation|0
mark|Highlighted text|0
time|Date / time|0
sub|Subscript|0
sup|Superscript|0
kbd|Keyboard key|0
samp|Sample output|0
var|Variable|0
del|Deleted text|0
ins|Inserted text|0
s|Strikethrough|0
q|Short quotation|0
wbr|Word break chance|1
template|Template|0
noscript|No-JavaScript fallback|0
datalist|Input suggestions|0
output|Calculation result|0
progress|Progress bar|0
meter|Meter|0
optgroup|Option group|0
track|Subtitle track|1
embed|Embedded content|1
object|Embedded object|0
param|Object parameter|1
map|Image map|0
area|Image map area|1
base|Base address|1
bdi|Bidirectional isolate|0
bdo|Bidirectional override|0
data|Machine-readable data|0
dfn|Definition|0
menu|Menu|0
ruby|Ruby annotation|0
rt|Ruby text|0
rp|Ruby parenthesis|0
slot|Web component slot|0""".split("\n")

ATTRS = """class|*|0|
id|*|0|
style|*|0|
title|*|0|
lang|*|0|
hidden|*|1|
tabindex|*|0|
role|*|0|button,navigation,main,banner,contentinfo,list,listitem,dialog,alert,img
aria-label|*|0|
data-|*|0|
dir|*|0|ltr,rtl
contenteditable|*|0|true,false
draggable|*|0|true,false
spellcheck|*|0|true,false
href|a,link,area,base|0|
src|img,script,audio,video,source,iframe,embed,track,input|0|
alt|img,area,input|0|
width|img,video,canvas,iframe,svg,embed,object,input,td,th,table|0|
height|img,video,canvas,iframe,svg,embed,object,input,td,th,table|0|
target|a,form,area,base|0|_blank,_self,_parent,_top
rel|a,link,area|0|stylesheet,icon,noopener,noreferrer,nofollow,preload,canonical
download|a,area|1|
type|input,button,script,link,source,style,embed,object,ol|0|text,password,email,number,date,time,checkbox,radio,submit,reset,button,file,hidden,range,color,search,tel,url,datetime-local,month,week,module,text/css,text/javascript
name|input,select,textarea,button,form,meta,iframe,fieldset,output,param,map|0|viewport,description,author,keywords,theme-color
value|input,option,button,li,data,meter,progress,param|0|
placeholder|input,textarea|0|
required|input,select,textarea|1|
disabled|input,select,textarea,button,fieldset,option,optgroup|1|
checked|input|1|
readonly|input,textarea|1|
selected|option|1|
multiple|select,input|1|
maxlength|input,textarea|0|
minlength|input,textarea|0|
min|input,meter,progress|0|
max|input,meter,progress|0|
step|input|0|
pattern|input|0|
autocomplete|input,form,select,textarea|0|on,off
autofocus|input,select,textarea,button|1|
for|label,output|0|
action|form|0|
method|form|0|get,post
enctype|form|0|multipart/form-data,application/x-www-form-urlencoded,text/plain
novalidate|form|1|
accept|input|0|image/*,video/*,audio/*,.pdf,.txt
colspan|td,th|0|
rowspan|td,th|0|
scope|th|0|row,col,rowgroup,colgroup
controls|video,audio|1|
autoplay|video,audio|1|
loop|video,audio|1|
muted|video,audio|1|
poster|video|0|
preload|video,audio|0|none,metadata,auto
playsinline|video|1|
loading|img,iframe|0|lazy,eager
srcset|img,source|0|
sizes|img,source|0|
charset|meta,script|0|utf-8
content|meta|0|width=device-width\\, initial-scale=1
http-equiv|meta|0|refresh,content-type
media|link,source,style|0|
integrity|link,script|0|
crossorigin|link,script,img,audio,video|0|anonymous,use-credentials
defer|script|1|
async|script|1|
rows|textarea|0|
cols|textarea|0|
wrap|textarea|0|soft,hard
open|details,dialog|1|
datetime|time,del,ins|0|
cite|blockquote,q,del,ins|0|
label|option,optgroup,track|0|
srclang|track|0|
kind|track|0|subtitles,captions,descriptions,chapters,metadata
frameborder|iframe|0|0,1
allowfullscreen|iframe|1|
sandbox|iframe|0|allow-scripts,allow-same-origin,allow-forms
allow|iframe|0|
list|input|0|
form|input,select,textarea,button,fieldset,output|0|
formaction|input,button|0|
size|input,select|0|
usemap|img|0|
onclick|*|0|
onchange|*|0|
oninput|*|0|
onsubmit|form|0|
onload|body,img,script,iframe,link|0|
onmouseover|*|0|
onkeydown|*|0|
onfocus|*|0|""".split("\n")

ENTS = """nbsp|(space)|copy|©|reg|®|trade|™|amp|&|lt|<|gt|>|quot|"|apos|'|hellip|…|mdash|—|ndash|–|laquo|«|raquo|»|bull|•|middot|·|euro|€|pound|£|yen|¥|cent|¢|deg|°|plusmn|±|times|×|divide|÷|frac12|½|frac14|¼|larr|←|rarr|→|uarr|↑|darr|↓|hearts|♥|check|✓|starf|★|infin|∞|ne|≠|le|≤|ge|≥|sect|§|para|¶|lsquo|‘|rsquo|’|ldquo|“|rdquo|”|eacute|é|egrave|è|agrave|à|uuml|ü|ouml|ö|auml|ä|ntilde|ñ|ccedil|ç|szlig|ß""".split("|")

CSS = """display position color background background-color background-image background-size background-position background-repeat margin margin-top margin-right margin-bottom margin-left padding padding-top padding-right padding-bottom padding-left border border-top border-bottom border-left border-right border-radius border-color border-width border-style width height min-width max-width min-height max-height font-family font-size font-weight font-style line-height letter-spacing text-align text-decoration text-transform text-shadow white-space word-break overflow overflow-x overflow-y opacity visibility z-index top right bottom left float clear box-shadow box-sizing cursor transition transform animation flex flex-direction flex-wrap flex-grow flex-shrink flex-basis justify-content align-items align-self align-content gap row-gap column-gap grid grid-template-columns grid-template-rows grid-column grid-row grid-area place-items object-fit object-position list-style list-style-type outline pointer-events user-select content filter backdrop-filter resize scroll-behavior aspect-ratio""".split()

P = r"""
Page|html5|HTML5 page skeleton|<!DOCTYPE html>\n<html lang='en'>\n<head>\n    <meta charset='utf-8'>\n    <meta name='viewport' content='width=device-width, initial-scale=1'>\n    <title>%{Page title|My page}</title>\n    <link rel='stylesheet' href='style.css'>\n</head>\n<body>\n    $0\n    <script src='script.js'></script>\n</body>\n</html>
Page|doctype|Doctype line|<!DOCTYPE html>\n$0
Page|comment|Comment|<!-- $0 -->
Page|viewport|Mobile viewport tag|<meta name='viewport' content='width=device-width, initial-scale=1'>$0
Page|favicon|Favicon (tab icon)|<link rel='icon' href='%{Icon file@image|favicon.ico}'>$0
Page|description|Search description|<meta name='description' content='%{Description}'>$0
Images|image|Image|<img src='%{Picture@image}' alt='%{Describe the picture}'>$0
Images|responsive|Image that fits the screen|<img src='%{Picture@image}' alt='%{Describe the picture}' style='max-width:100%; height:auto;'>$0
Links|link|Link - opens in the same tab|<a href='%{Web address|https://}'>%{Link text}</a>$0
Links|pagelink|Link to another page of my site (same tab)|<a href='%{Page|about.html}'>%{Link text}</a>$0
Links|newtab|Link - opens in a new tab|<a href='%{Web address|https://}' target='_blank' rel='noopener noreferrer'>%{Link text}</a>$0
Links|email|Email link|<a href='mailto:%{Email address}'>%{Link text|Email me}</a>$0
Links|download|Download link|<a href='%{File@image}' download>%{Link text|Download}</a>$0
Links|anchor|Jump link to a section|<a href='#%{Section id}'>%{Link text}</a>$0
Links|pagenewtab|Page of my site - opens in a new tab|<a href='%{Page|about.html}' target='_blank'>%{Link text}</a>$0
Links|samewindow|Link - replaces this window (_self)|<a href='%{Web address|https://}' target='_self'>%{Link text}</a>$0
Links|parent|Link - opens in the parent frame|<a href='%{Web address|https://}' target='_parent'>%{Link text}</a>$0
Links|top|Link - opens in the whole window (breaks out of frames)|<a href='%{Web address|https://}' target='_top'>%{Link text}</a>$0
Links|namedtab|Link - opens in a named tab (reuses it)|<a href='%{Web address|https://}' target='%{Tab name|mytab}'>%{Link text}</a>$0
Links|external|External link (new tab, no tracking, nofollow)|<a href='%{Web address|https://}' target='_blank' rel='noopener noreferrer nofollow'>%{Link text}</a>$0
Links|sponsored|Sponsored / advert link|<a href='%{Web address|https://}' target='_blank' rel='sponsored noopener'>%{Link text}</a>$0
Links|imagelink|Image that is a link|<a href='%{Link to|#}'><img src='%{Picture@image}' alt='%{Describe the picture}'></a>$0
Links|newtabimage|Image link - opens in a new tab|<a href='%{Link to|https://}' target='_blank' rel='noopener noreferrer'><img src='%{Picture@image}' alt='%{Describe the picture}'></a>$0
Links|phone|Phone number link (tap to call)|<a href='tel:%{Phone number|+44}'>%{Link text|Call us}</a>$0
Links|sms|Text message (SMS) link|<a href='sms:%{Phone number|+44}'>%{Link text|Text us}</a>$0
Links|emailsubject|Email link with subject|<a href='mailto:%{Email address}?subject=%{Subject|Hello}'>%{Link text|Email me}</a>$0
Links|pdf|PDF or file - opens in a new tab|<a href='%{File@image|file.pdf}' target='_blank' rel='noopener'>%{Link text|Open the PDF}</a>$0
Links|downloadas|Download link with a file name|<a href='%{File@image}' download='%{Saved as|file.pdf}'>%{Link text|Download}</a>$0
Links|sectionlink|Jump to a section on another page|<a href='%{Page|about.html}#%{Section id}'>%{Link text}</a>$0
Links|target|Place to jump to (id on a heading)|<h2 id='%{Section id}'>%{Heading}</h2>$0
Links|backtotop|Back to top link|<a href='#top'>Back to top</a>$0
Links|button|Link that looks like a button|<a href='%{Web address|https://}' style='display:inline-block; padding:10px 20px; background:#2a6edb; color:#fff; text-decoration:none; border-radius:6px;'>%{Button text|Click here}</a>$0
Links|tooltip|Link with a tooltip (hover text)|<a href='%{Web address|https://}' title='%{Tooltip text}'>%{Link text}</a>$0
Links|nolink|Link that does nothing (placeholder)|<a href='#' onclick='return false;'>%{Link text}</a>$0
Links|base|Make every link open in a new tab (in head)|<base target='_blank'>$0
Text|heading|Heading 1|<h1>%{Heading}</h1>$0
Text|paragraph|Paragraph|<p>%{Text}</p>$0
Text|bold|Bold text|<strong>%{Text}</strong>$0
Text|italic|Italic text|<em>%{Text}</em>$0
Text|quote|Quote|<blockquote>\n    %{Quote}\n</blockquote>$0
Text|codeblock|Code block|<pre><code>\n$0\n</code></pre>
Text|line|Horizontal line|<hr>$0
Lists|bullets|Bullet list|<ul>\n    <li>%{First item}</li>\n    <li>$0</li>\n</ul>
Lists|numbers|Numbered list|<ol>\n    <li>%{First item}</li>\n    <li>$0</li>\n</ol>
Lists|menu|Navigation menu|<nav>\n    <ul>\n        <li><a href='index.html'>Home</a></li>\n        <li><a href='%{Second page|about.html}'>%{Second link|About}</a></li>\n    </ul>\n</nav>$0
Table|table|Table (3 columns)|<table>\n    <thead>\n        <tr><th>%{Heading 1}</th><th>Heading 2</th><th>Heading 3</th></tr>\n    </thead>\n    <tbody>\n        <tr><td>$0</td><td></td><td></td></tr>\n    </tbody>\n</table>
Table|row|Table row|<tr><td>$0</td><td></td><td></td></tr>
Form|form|Contact form|<form action='%{Where to send it}' method='post'>\n    <label for='name'>Name</label>\n    <input type='text' id='name' name='name' required>\n    <label for='email'>Email</label>\n    <input type='email' id='email' name='email' required>\n    <label for='message'>Message</label>\n    <textarea id='message' name='message' rows='4'></textarea>\n    <button type='submit'>Send</button>\n</form>$0
Form|textbox|Text box with label|<label for='%{Id|field}'>%{Label}</label>\n<input type='text' id='%{Id|field}' name='%{Id|field}'>$0
Form|checkbox|Checkbox|<label><input type='checkbox' name='%{Name}'> %{Label}</label>$0
Form|dropdown|Drop-down list|<select name='%{Name}'>\n    <option value='1'>%{First choice}</option>\n    <option value='2'>$0</option>\n</select>
Form|button|Button|<button type='button' onclick='%{What to run|alert("Hello")}'>%{Button text}</button>$0
Layout|container|Centred container|<div style='max-width: 60rem; margin: 0 auto; padding: 1rem;'>\n    $0\n</div>
Layout|columns|Two columns|<div style='display: flex; gap: 1rem;'>\n    <div style='flex: 1;'>$0</div>\n    <div style='flex: 1;'></div>\n</div>
Layout|cards|Grid of cards|<div style='display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 1rem;'>\n    <div>$0</div>\n    <div></div>\n    <div></div>\n</div>
Layout|header|Page header|<header>\n    <h1>%{Site name}</h1>\n    $0\n</header>
Layout|footer|Page footer|<footer>\n    <p>&copy; %{Year|2026} %{Name}</p>\n</footer>$0
Media|video|Video|<video src='%{Video file@image}' controls width='100%'></video>$0
Media|audio|Audio player|<audio src='%{Audio file@image}' controls></audio>$0
Media|youtube|YouTube video|<iframe width='560' height='315' src='https://www.youtube.com/embed/%{Video id}' title='Video' allowfullscreen></iframe>$0
Media|map|Embedded page / map|<iframe src='%{Address}' width='100%' height='400' loading='lazy'></iframe>$0
Media|canvas|Canvas for drawing|<canvas id='canvas' width='480' height='320'></canvas>\n<script>\n    const ctx = document.getElementById('canvas').getContext('2d');\n    $0\n</script>
Code: JavaScript|script|Script block|<script>\n    $0\n</script>
Code: JavaScript|scriptfile|Script file link|<script src='%{File|script.js}' defer></script>$0
Code: JavaScript|getid|Find an element by id|const el = document.getElementById('%{Id}');$0
Code: JavaScript|query|Find elements with a selector|const items = document.querySelectorAll('%{Selector|.item}');$0
Code: JavaScript|listener|Run code when something happens|document.querySelector('%{Selector|button}').addEventListener('click', () => {\n    $0\n});
Code: JavaScript|function|Function|function %{Name|doSomething}(%{Inputs}) {\n    $0\n}
Code: JavaScript|forloop|Loop a number of times|for (let i = 0; i < %{Times|10}; i++) {\n    $0\n}
Code: JavaScript|foreach|Loop over a list|%{List|items}.forEach((item) => {\n    $0\n});
Code: JavaScript|fetch|Load JSON from a web address|fetch('%{Address}')\n    .then((res) => res.json())\n    .then((data) => {\n        $0\n    })\n    .catch((err) => console.error(err));
Code: JavaScript|timeout|Run code after a delay|setTimeout(() => {\n    $0\n}, %{Milliseconds|1000});
Code: JavaScript|interval|Run code repeatedly|setInterval(() => {\n    $0\n}, %{Milliseconds|1000});
Code: JavaScript|storage|Remember something in the browser|localStorage.setItem('%{Name}', %{Value});\nconst saved = localStorage.getItem('%{Name}');$0
Code: JavaScript|toggle|Toggle a CSS class|%{Element|el}.classList.toggle('%{Class|active}');$0
Code: JavaScript|log|Print to the console|console.log($0);
Code: JavaScript|submit|Handle a form submit|document.querySelector('form').addEventListener('submit', (e) => {\n    e.preventDefault();\n    $0\n});
Code: CSS|stylesheet|Style block|<style>\n    $0\n</style>
Code: CSS|center|Centre something on the page|display: flex;\njustify-content: center;\nalign-items: center;$0
Code: CSS|flex|Flex row|display: flex;\ngap: 1rem;\nalign-items: center;$0
Code: CSS|grid|Grid of columns|display: grid;\ngrid-template-columns: repeat(%{Columns|3}, 1fr);\ngap: 1rem;$0
Code: CSS|media|Phone-size rules|@media (max-width: 600px) {\n    $0\n}
Code: CSS|hover|Hover effect|%{Selector|a}:hover {\n    $0\n}
Code: CSS|transition|Smooth change|transition: all 0.3s ease;$0
Code: CSS|shadow|Box shadow|box-shadow: 0 2px 8px rgba(0, 0, 0, 0.25);$0
Code: CSS|gradient|Colour gradient|background: linear-gradient(135deg, %{From|#4facfe}, %{To|#00f2fe});$0
Code: CSS|rounded|Rounded corners|border-radius: 8px;$0
Code: CSS|reset|Simple reset|* {\n    box-sizing: border-box;\n    margin: 0;\n    padding: 0;\n}$0
Code: CSS|font|Font from Google Fonts|<link href='https://fonts.googleapis.com/css2?family=%{Font|Roboto}&display=swap' rel='stylesheet'>$0
Code: CSS|variables|Colour variables|:root {\n    --main: %{Colour|#0a84ff};\n}\n$0
""".strip().split("\n")


def build(out):
    lines = []
    for t in TAGS:
        p = t.split("|")
        tpl = p[3] if len(p) > 3 else ""
        lines.append("T|%s|%s|%s|%s" % (p[0], p[1], p[2], tpl))
    for a in ATTRS:
        p = a.split("|")
        lines.append("A|%s|%s|%s|%s" % (p[0], p[1], p[2], p[3] if len(p) > 3 else ""))
    for i in range(0, len(ENTS), 2):
        lines.append("E|%s|%s" % (ENTS[i], ENTS[i + 1]))
    for c in CSS:
        lines.append("C|" + c)
    for p in P:
        lines.append("P|" + p)
    data = ("\n".join(lines) + "\n").encode("utf-8")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, "wb").write(zlib.compress(data, 9))
    print(len(TAGS), "tags", len(ATTRS), "attributes", len(ENTS) // 2, "entities", len(CSS), "css", len(P), "phrases;", len(data), "->", os.path.getsize(out), "bytes")


if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    build(os.path.join(here, "..", "osimage", "system", "dict", "html.z"))
