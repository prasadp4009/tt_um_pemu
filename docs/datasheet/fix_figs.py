import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, FancyArrowPatch
NAVY="#123a5f"; TEAL="#0e7c86"; ORANGE="#e07b24"; GREY="#5a6b7a"; LIGHT="#eaf2f8"; GOLD="#c9a227"
plt.rcParams.update({"font.family":"DejaVu Sans","font.size":9})
def wave(ax,xs,ys,label,color=NAVY,title=None,xlabel=None):
    ax.step(xs,ys,where="post",color=color,lw=1.6)
    ax.set_ylabel(label,rotation=0,ha="right",va="center",fontsize=8.5,color=color)
    ax.set_ylim(-0.35,1.5); ax.set_yticks([]); ax.spines[["top","right","left"]].set_visible(False)
    if title: ax.set_title(title,fontsize=9,color=NAVY,loc="left")
    if xlabel: ax.set_xlabel(xlabel,fontsize=8)
    ax.tick_params(labelsize=7.5)
fig,axes=plt.subplots(6,1,figsize=(7.4,6.4))
fig.subplots_adjust(hspace=1.15,left=0.16,right=0.97,top=0.95,bottom=0.05)
bits=[1,0,1,0,1,0,0,1,0,1,1,1]
wave(axes[0],list(range(len(bits)))+[len(bits)],bits+[1],"HP_TX\n0xA5 ACK",NAVY,
     "Host port byte frame — UART-style, LSB first, idle high (autobaud on 0x00)","bit times (host baud, autobaud-locked)")
for i,t in enumerate(["idle","start","b0=1","0","1","0","0","1","0","b7=1","stop","idle"]):
    axes[0].text(i+0.5,1.3,t,ha="center",fontsize=6.5,color=GREY)
wave(axes[1],[0,1,15,16],[1,0,0,1],"CS#",TEAL,
     "SPI mode 0, 1 MHz — SCLK period 50 core cycles, zero deviation (measured)")
t=list(range(17)); wave(axes[2],t,[0,0,1,0,1,0,1,0,1,0,1,0,1,0,1,0,0],"SCLK",TEAL)
wave(axes[3],t,[0,1,0,1,0,0,1,0,1,1,1,1,0,0,1,1,0],"MOSI",ORANGE,None,"bit cells (50 cycles = 1 µs each at 50 MHz)")
wave(axes[4],[0,1,2,3,4,5,6,7,8,9,10],[1,1,0,1,0,1,0,1,0,1,1],"SCL",TEAL,
     "I²C 100 kHz — START, data, ACK, STOP; SCL period 499 cycles exact (measured)")
wave(axes[5],[0,1,2,4,6,8,9,10],[1,0,0,1,0,0,1,1],"SDA",ORANGE,None,"bus events (schematic shape, measured cycle counts)")
fig.savefig("/tmp/tarang-ds/figs/timing.png",dpi=300,bbox_inches="tight",facecolor="white"); plt.close(fig)
# UART appended as separate small fig merged via second image in doc? keep timing 6 rows; add uart fig
fig,ax=plt.subplots(figsize=(7.4,1.7)); fig.subplots_adjust(left=0.16,right=0.97,top=0.72,bottom=0.28)
bits=[1,0,1,0,1,0,0,1,0,1,1]
wave(ax,list(range(len(bits)))+[len(bits)],bits+[1],"UART TX\n0xA5",TEAL,
     "UART 115200 8N1 — bit cell 434 cycles exact, byte pitch 4349 cycles (measured)","bit cells (434 cycles = 8.68 µs each at 50 MHz)")
fig.savefig("/tmp/tarang-ds/figs/uart.png",dpi=300,bbox_inches="tight",facecolor="white"); plt.close(fig)
# flowchart 2 rows x 4
fig,ax=plt.subplots(figsize=(7.4,3.6)); ax.set_xlim(0,10); ax.set_ylim(0,5); ax.axis("off")
steps=[("RESET\nPROG mode\npins Hi-Z",LIGHT,NAVY),("AUTOBAUD\nsend 0x00",LIGHT,NAVY),
       ("LOAD_IMEM\n≤63 words/frame","#e6f4f6",TEAL),("VERIFY_IMEM\nbyte-identical","#e6f4f6",TEAL),
       ("GO\nPC ← 0","#fdf6e0",GOLD),("STREAM\nRX/TX FIFOs\nEVT + status","#fdf6e0",GOLD),
       ("OBSERVE\nRD_TRACE dump","#fff3e6",ORANGE),("HALT / RELOAD\nnew personality\nin ms",LIGHT,NAVY)]
pos=[]
for i,(t,fc,ec) in enumerate(steps):
    r,c=divmod(i,4); x=0.25+c*2.45; y=3.0-r*1.95; pos.append((x,y))
    ax.add_patch(FancyBboxPatch((x,y),2.05,1.35,boxstyle="round,pad=0.02,rounding_size=0.1",fc=fc,ec=ec,lw=1.2))
    ax.text(x+1.025,y+0.675,t,ha="center",va="center",fontsize=8.5,weight="bold")
    if i<7:
        if c<3: ax.add_patch(FancyArrowPatch((x+2.05,y+0.675),(x+2.45,y+0.675),arrowstyle="-|>",mutation_scale=12,color=NAVY,lw=1.3))
        else: ax.add_patch(FancyArrowPatch((x+1.0,y),(0.25+1.0,3.0),arrowstyle="-|>",mutation_scale=12,color=NAVY,lw=1.3,
                                           connectionstyle="arc3,rad=-0.25"))
ax.text(5,4.75,"Programming sequence — load, verify, run, stream, observe, reload",ha="center",fontsize=9,color=GREY)
ax.text(5,0.55,"reload loop — no power cycle; data-RAM contents preserved",ha="center",fontsize=8,color=GREY)
fig.savefig("/tmp/tarang-ds/figs/flow.png",dpi=300,bbox_inches="tight",facecolor="white"); plt.close(fig)
print("fixed")
