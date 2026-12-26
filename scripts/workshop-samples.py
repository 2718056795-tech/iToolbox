"""Synthetic QA only. Python dependencies stay off the device."""
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile,ZIP_DEFLATED
from PIL import Image,ImageDraw,ImageFont,ImageFilter
from reportlab.pdfgen.canvas import Canvas
from reportlab.lib.pagesizes import A4
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.cidfonts import UnicodeCIDFont
from reportlab.lib.utils import ImageReader
from pypdf import PdfReader
import random

pdfmetrics.registerFont(UnicodeCIDFont("STSong-Light"))
samples={}
def pdf(name,count,draw,locked=False):
    buf=BytesIO()
    c=Canvas(buf,pagesize=A4,invariant=1,pageCompression=1,encrypt="2468" if locked else None)
    for i in range(1,count+1):
        draw(c,i)
        c.showPage()
    c.save()
    data=buf.getvalue()
    reader=PdfReader(BytesIO(data))
    if locked:
        assert reader.is_encrypted and reader.decrypt("2468")
    assert len(reader.pages)==count
    samples[name]=data

def table(c,n):
    c.setFont("STSong-Light",20)
    c.drawString(45,785,f"合成票据 / Sample {n}")
    x=[45,215,307,430,552]
    for i in range(6):
        c.line(x[0],720-50*i,x[-1],720-50*i)
    for j,left in enumerate(x):
        c.line(left,720,left,520 if j in [1,2] else 470)
    rows=[["编号","金额","比例","备注"],["000123","-15.30","12.5%","对照"],
          ["000124","12.00","","B"],[f"00012{n+4}","0.35","1.2E-7","12 kg"],["合计 / Total","","","-2.95"]]
    c.setFont("STSong-Light",15)
    for i,row in enumerate(rows):
        for left,v in zip(x,row):
            c.drawString(left+9,688-i*50,v)
    c.setFont("Helvetica",13)
    c.drawString(45,398,"Long identifier: 001234567890123456789")

def page(c,n):
    c.setFont("Helvetica",25)
    c.drawString(45,770,f"Page {n:03d} / 105")
    c.setFont("STSong-Light",14)
    for col in range(2):
        for row in range(18):
            c.drawString(45+col*256,700-30*row,f"第 {col+1} 栏 · 第 {row+1} 行 / test {n}")

def picture(name,w,h,label,mode="RGB"):
    im=Image.new(mode,(w,h),"white" if mode=="RGB" else (0,0,0,0))
    d=ImageDraw.Draw(im)
    d.rectangle((25,25,w-26,h-26),outline="#17565f",width=7)
    font=ImageFont.truetype("DejaVuSans.ttf",max(24,min(110,w//22)))
    for y in range(60,h-55,260):
        d.text((50,y),f"{label} {y//260+1:02d}",font=font,fill="#123950")
    return im

def put(name,image):
    data=BytesIO()
    image.save(data,"PNG" if name.endswith("png") else "JPEG",quality=92)
    samples[name]=data.getvalue()

pdf("01-table.pdf",2,table)
pdf("02-columns-105.pdf",105,page)
pdf("03-locked-2468.pdf",1,table,True)
for side in ["Front","Back"]:
    put(f"04-{side}.png",picture(side,1011,638,side+" - TEST"))
put("05-transparent.png",picture("alpha",720,1200,"Alpha","RGBA"))
put("06-long.png",picture("long",530,12000,"Tall page"))
put("07-large.jpg",picture("large",5200,3800,"Large input"))
r=random.Random(42)
scan=Image.new("L",(1500,1950),"white")
d=ImageDraw.Draw(scan)
for y in range(1950):
    d.line((0,y,1499,y),fill=245-abs(y-910)//13)
for i in range(90000):
    x,y=r.randrange(1500),r.randrange(1950)
    d.point((x,y),fill=r.randrange(130,246))
font=ImageFont.truetype("DejaVuSans.ttf",56)
for i in range(15):
    d.text((84,100+i*110),f"TEST RECEIPT {i+1:03d}     -15.30     12.5%",fill=20,font=font)
put("08-gray-scan.jpg",scan)
def draw_scan(c,n):
    c.translate(297,421)
    c.rotate(1.7 if n==2 else 0)
    c.drawImage(ImageReader(BytesIO(samples["08-gray-scan.jpg"])),-265,-345,530,690)
pdf("09-no-text.pdf",2,draw_scan)
assert not PdfReader(BytesIO(samples["09-no-text.pdf"])).pages[0].extract_text()
samples["10-damaged.pdf"]=b"%PDF-1.7\nincomplete"
samples["11-empty.txt"]=b""
samples["12-a/same.txt"]="第一份".encode()
samples["12-b/same.txt"]="第二份".encode()
nested=BytesIO()
with ZipFile(nested,"w",compression=ZIP_DEFLATED) as z:
    for n,b in samples.items():
        if n.startswith("12-"): z.writestr(n,b)
samples["13-same-names.zip"]=nested.getvalue()
samples["14-mixed.csv"]="\ufeff编号,金额,比例,备注\r\n000123,-15.30,12.5%,\r\n12345678901234567890,0.25,,1.2E-7\r\n".encode()
def chinese(c, n):
    c.setFont("STSong-Light", 20)
    c.drawString(48, 780, "文档工坊测试")
    c.drawString(48, 726, "用本机副本核对顺序和文字。")
def english(c, n):
    c.setFont("Helvetica", 20)
    c.drawString(48, 780, "Workshop test page")
    c.drawString(48, 726, "Compare the original PDF and the new copy.")
pdf("15-chinese.pdf", 1, chinese)
pdf("16-english.pdf", 1, english)
put("17-blurry.jpg", scan.filter(ImageFilter.GaussianBlur(3.2)).rotate(-4, fillcolor=200))
samples["README.txt"]="合成测试资料，先用系统文件解包。03 打开口令 2468。10、11 故意损坏或为空。13 解压后应有两个不同内容的文件。".encode()
out=Path("Docs/WorkshopCheck.zip")
with ZipFile(out,"w",compression=ZIP_DEFLATED) as z:
    for name,data in samples.items(): z.writestr(name,data)
with ZipFile(out) as z:
    assert z.testzip() is None
    print(len(z.infolist()),"entries",out.stat().st_size,"bytes")
