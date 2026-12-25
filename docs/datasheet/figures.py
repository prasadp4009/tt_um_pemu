import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, Rectangle, FancyArrowPatch, Circle
import os
OUT="/tmp/tarang-ds/figs"; os.makedirs(OUT,exist_ok=True)
NAVY="#123a5f"; TEAL="#0e7c86"; ORANGE="#e07b24"; GREY="#5a6b7a"; LIGHT="#eaf2f8"; GOLD="#c9a227"
plt.rcParams.update({"font.family":"DejaVu Sans","font.size":9,"axes.edgecolor":GREY})

def save(fig,name):
    fig.savefig(f"{OUT}/{name}",dpi=300,bbox_inches="tight",facecolor="white"); plt.close(fig); print(name)

def box(ax,x,y,w,h,text,fc=LIGHT,ec=NAVY,fs=9,bold=False,tc="#10222e"):
    ax.add_patch(FancyBboxPatch((x,y),w,h,boxstyle="round,pad=0.02,rounding_size=0.08",fc=fc,ec=ec,lw=1.2))
    ax.text(x+w/2,y+h/2,text,ha="center",va="center",fontsize=fs,weight="bold" if bold else "normal",color=tc)

def arrow(ax,p1,p2,text=None,color=NAVY,fs=7.5,style="-|>"):
    ax.add_patch(FancyArrowPatch(p1,p2,arrowstyle=style,mutation_scale=11,color=color,lw=1.2,shrinkA=1,shrinkB=1))
    if text: ax.text((p1[0]+p2[0])/2,(p1[1]+p2[1])/2+0.12,text,ha="center",fontsize=fs,color=color,
                      bbox=dict(fc="white",ec="none",pad=0.5))

# 1 Pinout
fig,ax=plt.subplots(figsize=(7.2,4.6)); ax.set_xlim(0,10); ax.set_ylim(0,6.4); ax.axis("off")
box(ax,3.4,0.7,3.2,5.0,"TARANG\ntt_um_pemu\n\n8×4 tiles\nIHP SG13G2",fc=NAVY,ec=NAVY,fs=12,bold=True,tc="white")
left=[("ui[0]","HP_RX — host in"),("ui[1..7]","unused"),("clk","core clock"),("rst_n","reset (active low)"),("ena","select / mode"),("VPWR","core supply"),("VGND","ground")]
right=[(f"uio[{i}]",f"PIN{i} — protocol") for i in range(8)]+[("uo[0]","HP_TX — host out"),("uo[1..7]","tied 0")]
for i,(p,d) in enumerate(left):
    y=5.35-i*0.68; ax.plot([2.2,3.4],[y,y],color=NAVY,lw=1.2); ax.add_patch(Circle((2.2,y),0.05,color=ORANGE))
    ax.text(2.1,y,f"{p}  ",ha="right",va="center",fontsize=8.5,weight="bold",color=NAVY)
    ax.text(2.1,y-0.24,d+"  ",ha="right",va="center",fontsize=7,color=GREY)
for i,(p,d) in enumerate(right):
    y=5.55-i*0.52; ax.plot([6.6,7.8],[y,y],color=TEAL,lw=1.2); ax.add_patch(Circle((7.8,y),0.05,color=ORANGE))
    ax.text(7.9,y,f"  {p}",ha="left",va="center",fontsize=8.5,weight="bold",color=NAVY)
    ax.text(9.05,y,d,ha="left",va="center",fontsize=7,color=GREY)
ax.text(5,6.15,"Pin configuration — 24 Tiny Tapeout pins + clock, reset, select, supplies",ha="center",fontsize=9,color=GREY)
save(fig,"pinout.png")

# 2 Block diagram
fig,ax=plt.subplots(figsize=(7.4,4.8)); ax.set_xlim(0,10); ax.set_ylim(0,6.5); ax.axis("off")
box(ax,0.3,2.6,1.7,1.4,"HOST\nMCU / PC\nUSB-UART",fc="#fff3e6",ec=ORANGE,bold=True)
box(ax,2.6,2.6,1.8,1.4,"HOST PORT\nu_host\nframed serial\nACK / NACK",fc=LIGHT)
box(ax,5.0,3.9,2.2,1.7,"PROTOCOL ENGINE\nu_pe · Tarang-32\n16×16-bit GPRs\ntimed ISA, 9-bit PC",fc="#e6f4f6",ec=TEAL,bold=True)
box(ax,5.0,1.0,2.2,1.5,"OBSERVER\nu_obs\nEDGE/PATTERN/PULSE\n32-bit timestamps",fc="#fdf6e0",ec=GOLD,bold=True)
box(ax,7.9,4.6,1.8,0.95,"u_imem\n512×32 SRAM",fs=8)
box(ax,7.9,3.45,1.8,0.95,"u_dram  512×32\n2 KiB data RAM",fs=8)
box(ax,7.9,1.25,1.8,0.95,"u_tmem 1024×8\n204 trace entries",fs=8)
box(ax,2.6,0.35,1.8,0.95,"PIN FABRIC\nPDIR·PMASK·PMODE\n2-FF synchroniser",fs=8)
box(ax,0.3,0.35,1.7,0.95,"TARGET\ndevice / bus\nPIN0–PIN7",fc="#fff3e6",ec=ORANGE,bold=True)
arrow(ax,(2.0,3.5),(2.6,3.5),"HP_RX/TX")
arrow(ax,(4.4,3.9),(5.0,4.6),"load · GO · FIFOs")
arrow(ax,(4.4,2.9),(5.0,1.9),"RD_TRACE")
arrow(ax,(7.2,5.2),(7.9,5.1),"fetch"); arrow(ax,(7.2,4.3),(7.9,3.95),"window")
arrow(ax,(7.2,1.7),(7.9,1.7),"entries")
arrow(ax,(5.6,3.9),(4.0,1.3),"pin ops")
arrow(ax,(5.6,1.0),(4.0,0.9),"watch (no PE path to trace)")
arrow(ax,(2.6,0.8),(2.0,0.8),"8 pins")
ax.text(5,6.25,"Functional block diagram — engine, independent Observer, host port, three SRAMs",ha="center",fontsize=9,color=GREY)
save(fig,"block.png")

# 3 Typical application
fig,ax=plt.subplots(figsize=(7.4,4.9)); ax.set_xlim(0,10); ax.set_ylim(0,6.6); ax.axis("off")
box(ax,0.3,3.9,2.0,1.5,"HOST\nMCU / RP2040\nor USB-UART",fc="#fff3e6",ec=ORANGE,bold=True)
box(ax,3.9,3.6,2.3,2.1,"TARANG\ntt_um_pemu\n\n50 MHz clk\nrst_n · ena",fc=NAVY,ec=NAVY,bold=True,tc="white")
box(ax,7.8,4.9,2.0,1.1,"I²C / 1-Wire /\nDHT22 device",fc="#e6f4f6",ec=TEAL)
box(ax,7.8,3.55,2.0,1.1,"SPI / QSPI /\nflash · radio",fc="#e6f4f6",ec=TEAL)
box(ax,7.8,2.2,2.0,1.1,"CAN / LIN /\nDMX transceiver",fc="#fdf6e0",ec=GOLD)
box(ax,7.8,0.85,2.0,1.1,"USB D− / D+\n1.5 Mb/s LS",fc="#fdf6e0",ec=GOLD)
box(ax,0.3,1.2,2.0,1.3,"3.3 V logic rail\n+ decoupling\nper TT board",fc=LIGHT)
arrow(ax,(2.3,4.9),(3.9,5.0),"HP_RX (ui[0])")
arrow(ax,(3.9,4.3),(2.3,4.3),"HP_TX (uo[0])")
arrow(ax,(6.2,5.45),(7.8,5.45),"SCL/SDA + pull-ups")
arrow(ax,(6.2,4.75),(7.8,4.1),"SCLK·MOSI·CS#·MISO")
arrow(ax,(6.2,4.05),(7.8,2.75),"TXD/RXD logic → PHY")
arrow(ax,(6.2,3.75),(7.8,1.4),"PIN0=D+ PIN1=D− *")
arrow(ax,(2.3,1.85),(3.9,3.9),"VPWR / VGND")
ax.text(5,0.35,"* USB: logic-level D−/D+ drive; series/pull-up network per USB LS spec and TT board.  CAN/LIN/DMX/MIDI need their external transceiver/driver — Tarang speaks logic levels.",ha="center",fontsize=7.5,color=GREY,wrap=True)
ax.text(5,6.35,"Typical application circuit",ha="center",fontsize=9,color=GREY)
save(fig,"application.png")

# 4 Host frame + waveforms
def wave(ax,xs,ys,label,color=NAVY):
    ax.step(xs,ys,where="post",color=color,lw=1.6); ax.set_ylabel(label,rotation=0,ha="right",va="center",fontsize=8.5,color=color)
    ax.set_ylim(-0.35,1.45); ax.set_yticks([]); ax.spines[["top","right","left"]].set_visible(False)
fig,axes=plt.subplots(4,1,figsize=(7.4,5.2),sharex=False)
fig.subplots_adjust(hspace=0.9,left=0.16,right=0.97,top=0.92,bottom=0.07)
# host byte 0xA5 LSB first: start0,1,0,1,0,0,1,0,1,stop1
bits=[1,0,1,0,1,0,0,1,0,1,1,1]; xs=list(range(len(bits)))+[len(bits)]
wave(axes[0],xs,bits+[1],"HP_TX\n0xA5 ACK")
for i,t in enumerate(["idle","start","b0=1","0","1","0","0","1","0","b7=1","stop","idle"]):
    axes[0].text(i+0.5,1.28,t,ha="center",fontsize=6.5,color=GREY)
axes[0].set_title("Host port byte frame — UART-style, LSB first, idle high (autobaud on 0x00)",fontsize=9,color=NAVY,loc="left")
axes[0].set_xlabel("bit times (host baud, autobaud-locked)",fontsize=8)
# SPI
t=[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16]
wave(axes[1],[0,1,15,16],[1,0,0,1],"CS#",TEAL)
sclk=[0,0,1,0,1,0,1,0,1,0,1,0,1,0,1,0,0]
wave(axes[1],t,sclk,"SCLK",TEAL)
mosi=[0,1,0,1,0,0,1,0,1,1,1,1,0,0,1,1,0]
wave(axes[1],t,mosi,"MOSI",ORANGE)
axes[1].set_title("SPI mode 0, 1 MHz — SCLK period 50 core cycles, zero deviation (measured)",fontsize=9,color=NAVY,loc="left")
axes[1].set_xlabel("bit cells (50 cycles = 1 µs each at 50 MHz)",fontsize=8)
# I2C
wave(axes[2],[0,1,2,3,4,5,6,7,8,9,10],[1,1,0,1,0,1,0,1,0,1,1],"SCL",TEAL)
wave(axes[2],[0,1,2,4,6,8,9,10],[1,0,0,1,0,0,1,1],"SDA",ORANGE)
axes[2].set_title("I²C 100 kHz — START, data, ACK, STOP; SCL period 499 cycles exact (measured)",fontsize=9,color=NAVY,loc="left")
axes[2].set_xlabel("bus events (schematic shape, measured cycle counts)",fontsize=8)
# UART
bits=[1,0,1,0,1,0,0,1,0,1,1]; wave(axes[3],list(range(len(bits)))+[len(bits)],bits+[1],"UART TX\n0xA5",TEAL)
axes[3].set_title("UART 115200 8N1 — bit cell 434 cycles exact, byte pitch 4349 cycles (measured)",fontsize=9,color=NAVY,loc="left")
axes[3].set_xlabel("bit cells (434 cycles = 8.68 µs each at 50 MHz)",fontsize=8)
for a in axes: a.tick_params(labelsize=7.5)
save(fig,"timing.png")

# 5 Programming flowchart
fig,ax=plt.subplots(figsize=(7.4,3.4)); ax.set_xlim(0,10); ax.set_ylim(0,4.6); ax.axis("off")
steps=[("RESET\nPROG mode\npins Hi-Z",LIGHT,NAVY),("AUTOBAUD\nsend 0x00",LIGHT,NAVY),
       ("LOAD_IMEM\n≤63 words/frame","#e6f4f6",TEAL),("VERIFY_IMEM\nbyte-identical","#e6f4f6",TEAL),
       ("GO\nPC ← 0","#fdf6e0",GOLD),("STREAM\nRX/TX FIFOs\nEVT + status","#fdf6e0",GOLD),
       ("OBSERVE\nRD_TRACE dump","#fff3e6",ORANGE),("HALT / RELOAD\nnew personality\nin ms",LIGHT,NAVY)]
for i,(t,fc,ec) in enumerate(steps):
    x=0.15+i*1.23; box(ax,x,1.7,1.12,1.5,t,fc=fc,ec=ec,fs=7.5,bold=True)
    if i<7: arrow(ax,(x+1.12,2.45),(x+1.23,2.45))
ax.annotate("",xy=(2.9,1.55),xytext=(9.2,1.55),arrowprops=dict(arrowstyle="-|>",color=GREY,lw=1.2,connectionstyle="arc3,rad=0.18"))
ax.text(6.0,0.75,"reload loop — no power cycle; data RAM contents preserved",ha="center",fontsize=8,color=GREY)
ax.text(5,4.3,"Programming sequence — load, verify, run, stream, observe, reload",ha="center",fontsize=9,color=GREY)
save(fig,"flow.png")

# 6 Die floorplan
fig,ax=plt.subplots(figsize=(7.4,3.2)); ax.set_xlim(0,1724); ax.set_ylim(0,711); ax.set_aspect("equal")
ax.add_patch(Rectangle((0,0),1724,711,fc="#f4f8fb",ec=NAVY,lw=1.6))
for x in range(0,1725,216): ax.plot([x,x],[0,711],color="#c7d6e2",lw=0.7)
for y in range(0,712,178): ax.plot([0,1724],[y,y],color="#c7d6e2",lw=0.7)
for (x,label) in [(206,"u_imem\n512×32"),(1127,"u_tmem\n1024×8"),(1296,"u_dram\n512×32")]:
    ax.add_patch(Rectangle((x,20),150,520,fc=TEAL,ec=NAVY,alpha=0.85))
    ax.text(x+75,280,label,ha="center",va="center",color="white",fontsize=8,weight="bold",rotation=90)
ax.text(720,430,"PE core · Observer · host port\n(stdcell, 24.9 % utilisation)",ha="center",fontsize=9,color=NAVY)
ax.text(862,650,"1724.16 µm  (8 tiles)",ha="center",fontsize=9,color=GREY)
ax.text(60,355,"710.64 µm\n(4 tiles)",ha="center",fontsize=9,color=GREY,rotation=90)
ax.set_xticks([]); ax.set_yticks([]); ax.set_title("Die floorplan schematic — SRAM macro placement (x from hardening report)",fontsize=9,color=GREY,loc="left")
save(fig,"floorplan.png")
print("done")
