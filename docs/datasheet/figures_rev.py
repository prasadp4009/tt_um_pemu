import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch, Rectangle, Circle
import os
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),"figs"); os.makedirs(OUT,exist_ok=True)
NAVY="#123a5f"; TEAL="#0e7c86"; ORANGE="#e07b24"; GREY="#5a6b7a"; LIGHT="#eaf2f8"; GOLD="#c9a227"; INK="#10222e"
plt.rcParams.update({"font.family":"DejaVu Sans","font.size":9})

def save(fig,name):
    fig.savefig(f"{OUT}/{name}",dpi=300,bbox_inches="tight",facecolor="white"); plt.close(fig); print(name)

def box(ax,x,y,w,h,text,fc=LIGHT,ec=NAVY,fs=9,bold=False,tc=INK,lw=1.3):
    ax.add_patch(FancyBboxPatch((x,y),w,h,boxstyle="round,pad=0.015,rounding_size=0.06",fc=fc,ec=ec,lw=lw,zorder=3))
    ax.text(x+w/2,y+h/2,text,ha="center",va="center",fontsize=fs,weight="bold" if bold else "normal",color=tc,zorder=4)
    return (x,y,w,h)

def wire(ax,pts,color=NAVY,label=None,lx=None,ly=None,fs=7.6,arrow=True,ha="left",both=False):
    """Orthogonal polyline; arrowhead drawn manually on final segment."""
    xs=[p[0] for p in pts]; ys=[p[1] for p in pts]
    ax.plot(xs,ys,color=color,lw=1.35,zorder=2,solid_capstyle="round")
    def head(p,q):
        dx,dy=q[0]-p[0],q[1]-p[1]; L=max(abs(dx),abs(dy),1e-9); ux,uy=dx/L,dy/L
        s=0.13; px,py=-uy,ux
        ax.plot([q[0],q[0]-s*ux+s*0.45*px,q[0]-s*ux-s*0.45*px,q[0]],
                [q[1],q[1]-s*uy+s*0.45*py,q[1]-s*uy-s*0.45*py,q[1]],color=color,lw=1.35,zorder=2)
    if arrow: head(pts[-2],pts[-1])
    if both: head(pts[1],pts[0])
    if label:
        ax.text(lx,ly,label,ha=ha,va="center",fontsize=fs,color=color,zorder=5,
                bbox=dict(fc="white",ec="none",pad=1.2))

def dot(ax,x,y,color=NAVY):
    ax.add_patch(Circle((x,y),0.045,color=color,zorder=6))

def badge(ax,x,y,n,color=ORANGE):
    ax.add_patch(Circle((x,y),0.14,color=color,zorder=7))
    ax.text(x,y,str(n),ha="center",va="center",fontsize=7.5,weight="bold",color="white",zorder=8)

# ---------- §5 Typical application (orthogonal) ----------
fig,ax=plt.subplots(figsize=(7.4,5.0)); ax.set_xlim(0,10); ax.set_ylim(0,6.9); ax.axis("off")
box(ax,0.25,4.55,2.05,1.45,"HOST\nMCU / RP2040\nor USB-UART",fc="#fff3e6",ec=ORANGE,bold=True)
box(ax,0.25,1.05,2.05,1.25,"3.3 V logic rail\n+ decoupling\nper TT board",fc=LIGHT)
box(ax,4.05,2.15,2.25,3.55,"TARANG\ntt_um_pemu\n\nPIN0-PIN7\nprotocol pins",fc=NAVY,ec=NAVY,bold=True,tc="white")
targets=[(5.70,"I2C / 1-Wire /\nDHT22 device","SCL/SDA\n+ pull-ups"),
         (4.65,"SPI / QSPI flash\nradio module","SCLK/MOSI\nCS#/MISO"),
         (3.60,"CAN / LIN / DMX\ntransceiver","logic\nTXD/RXD"),
         (2.55,"USB D- / D+\n1.5 Mb/s LS","PIN0=D+\nPIN1=D- *")]
for cy,t,lab in targets:
    box(ax,7.95,cy-0.5,1.85,1.0,t,fc="#e6f4f6" if cy>3.5 else "#fdf6e0",ec=TEAL if cy>3.5 else GOLD,fs=8.5)
    wire(ax,[(6.30,cy),(7.95,cy)],color=TEAL,label=lab,lx=7.12,ly=cy+0.30,ha="center",fs=7.3)
# host wires: straight horizontals into Tarang left edge ports
wire(ax,[(2.30,5.45),(4.05,5.45)],color=NAVY,label="HP_RX  ui[0]",lx=2.42,ly=5.68)
wire(ax,[(4.05,4.85),(2.30,4.85)],color=NAVY,label="HP_TX  uo[0]",lx=2.42,ly=5.08)
# supply: orthogonal route under host, up into Tarang bottom
wire(ax,[(2.30,1.65),(5.15,1.65),(5.15,2.15)],color=GREY,label="VPWR / VGND",lx=3.05,ly=1.88)
# clock/reset/select into Tarang bottom-left port
wire(ax,[(4.45,1.05),(4.45,2.15)],color=GREY,label="clk . rst_n . ena",lx=4.45,ly=0.82,ha="center")
dot(ax,5.15,1.65,GREY)
ax.text(5,6.62,"Typical application circuit",ha="center",fontsize=10,color=GREY)
ax.text(5,0.28,"* USB: logic-level D-/D+ drive; series/pull-up network per USB LS spec and TT board.\nCAN/LIN/DMX/MIDI need their external transceiver/driver - Tarang speaks logic levels.",
        ha="center",fontsize=7.6,color=GREY)
save(fig,"application.png")

# ---------- §8 Block diagram (orthogonal channels) ----------
fig,ax=plt.subplots(figsize=(7.4,5.1)); ax.set_xlim(0,10); ax.set_ylim(0,7.0); ax.axis("off")
box(ax,0.25,4.55,1.65,1.25,"HOST\nMCU / PC",fc="#fff3e6",ec=ORANGE,bold=True)
box(ax,2.75,4.55,1.75,1.25,"HOST PORT\nu_host\nframed serial",fc=LIGHT)
box(ax,5.55,4.75,2.05,1.45,"PROTOCOL\nENGINE u_pe\n16x16 GPRs\ntimed ISA",fc="#e6f4f6",ec=TEAL,bold=True,fs=8.3)
box(ax,5.55,1.55,2.05,1.35,"OBSERVER\nu_obs\nEDGE/PATTERN\nPULSE\n32-bit ts",fc="#fdf6e0",ec=GOLD,bold=True,fs=8.3)
box(ax,8.45,5.55,1.40,0.85,"u_imem\n512x32",fs=8.5)
box(ax,8.45,4.45,1.40,0.85,"u_dram\n512x32",fs=8.5)
box(ax,8.45,1.80,1.40,0.85,"u_tmem\n1024x8",fs=8.5)
box(ax,2.75,1.55,1.75,1.15,"PIN FABRIC\nPDIR/PMASK\nPMODE, 2-FF sync",fs=7.8)
box(ax,0.25,1.55,1.65,1.15,"TARGET\ndevice / bus\nPIN0-PIN7",fc="#fff3e6",ec=ORANGE,bold=True,fs=8.5)
# host <-> host port (two straight wires)
wire(ax,[(1.90,5.45),(2.75,5.45)],label="HP_RX",lx=1.95,ly=5.68,fs=7.3)
wire(ax,[(2.75,4.90),(1.90,4.90)],label="HP_TX",lx=1.95,ly=5.13,fs=7.3)
# host port -> PE : right along y=5.55 then up into PE left edge
wire(ax,[(4.50,5.55),(5.10,5.55),(5.10,5.95),(5.55,5.95)],color=TEAL,label="load . GO . RX/TX FIFOs",lx=4.55,ly=6.42,fs=7.3)
# host port -> Observer readout : down channel x=4.85, right into Observer left
wire(ax,[(4.85,4.55),(4.85,2.55),(5.55,2.55)],color=GOLD,label="RD_TRACE",lx=4.78,ly=4.05,fs=7.3,ha="right")
# PE <-> SRAMs straight / elbow
wire(ax,[(7.60,5.98),(8.45,5.98)],color=TEAL,label="fetch",lx=7.66,ly=6.20,fs=7.3)
wire(ax,[(7.60,5.05),(8.05,5.05),(8.05,4.88),(8.45,4.88)],color=TEAL,label="DRAM window",lx=7.62,ly=5.28,fs=7.3)
wire(ax,[(7.60,2.22),(8.45,2.22)],color=GOLD,label="entries",lx=7.66,ly=2.45,fs=7.3)
# PE -> pin fabric : down channel x=5.95, left into fabric top-right
wire(ax,[(5.95,4.75),(5.95,3.35),(4.10,3.35),(4.10,2.70)],color=TEAL,label="PSET / PGET / WAIT / CAP",lx=5.02,ly=3.58,fs=7.3,ha="center")
# synchronised pins -> Observer : right from fabric, up channel, into Observer bottom
wire(ax,[(4.50,1.95),(6.55,1.95),(6.55,1.55)],color=GOLD,label="sync pins (watch)",lx=5.02,ly=1.70,fs=7.3,ha="center")
# pin fabric <-> target
wire(ax,[(2.75,2.12),(1.90,2.12)],color=ORANGE,label="PIN0-PIN7",lx=1.95,ly=2.92,fs=7.3,both=True)
ax.text(5,6.78,"Functional block diagram - engine, independent Observer, host port, three SRAMs",ha="center",fontsize=9.5,color=GREY)
ax.text(5,0.95,"No arrow from the protocol engine to trace memory: the PE can never read the Observer trace.\nReadout is host-only (RD_TRACE); capture therefore costs the engine zero cycles.",
        ha="center",fontsize=8,color=NAVY)
save(fig,"block.png")

# ---------- Architecture / datapath showcase ----------
fig,ax=plt.subplots(figsize=(7.4,8.6)); ax.set_xlim(0,10); ax.set_ylim(0,11.6); ax.axis("off")
# chip boundary
ax.add_patch(Rectangle((0.55,0.85),8.9,10.15,fc="#fbfdff",ec=NAVY,lw=1.8,zorder=1))
ax.text(5,11.22,"TARANG  tt_um_pemu  -  internal architecture and dataflow",ha="center",fontsize=10.5,weight="bold",color=NAVY)
# SRAM row
box(ax,1.05,9.55,1.95,1.05,"u_imem 512x32\nprogram SRAM",fc=LIGHT,fs=8.5,bold=True)
box(ax,4.05,9.55,1.95,1.05,"u_dram 512x32\n2 KiB data RAM",fc=LIGHT,fs=8.5,bold=True)
box(ax,7.05,9.55,1.95,1.05,"u_tmem 1024x8\n204 trace entries",fc="#fdf6e0",ec=GOLD,fs=8.5,bold=True)
# PE core container
ax.add_patch(FancyBboxPatch((2.85,4.55),4.35,4.45,boxstyle="round,pad=0.015,rounding_size=0.08",fc="#eef7f8",ec=TEAL,lw=1.6,zorder=2))
ax.text(5.02,8.78,"u_pe PROTOCOL ENGINE (single-cycle)",ha="center",fontsize=8.8,weight="bold",color=TEAL,zorder=4)
box(ax,3.10,7.75,1.75,0.78,"PC (9-bit)\n+ fetch",fc="white",ec=TEAL,fs=8.3)
box(ax,5.20,7.75,1.75,0.78,"decode +\ndelay counter d",fc="white",ec=TEAL,fs=8.3)
box(ax,3.10,6.55,1.75,0.92,"GPR file\n16 x 16-bit",fc="white",ec=TEAL,fs=8.3)
box(ax,5.20,6.55,1.75,0.92,"ALU + flags\nZ / N / C",fc="white",ec=TEAL,fs=8.3)
box(ax,3.10,5.35,1.75,0.92,"CALL stack\n4 deep",fc="white",ec=TEAL,fs=8.3)
box(ax,5.20,5.35,1.75,0.92,"sreg bus\nMRS / MSR",fc="white",ec=TEAL,fs=8.3)
ax.text(5.02,4.82,"timing contract: every instruction = 1 + d cycles, no stalls",ha="center",fontsize=7.8,color=GREY,zorder=4)
# host port + FIFOs
box(ax,0.90,6.90,1.55,1.55,"HOST PORT\nu_host\nautobaud\nframing\nACK/NACK",fc="#fff3e6",ec=ORANGE,fs=8.3,bold=True)
box(ax,0.90,5.35,1.55,1.15,"RX FIFO 16x16\nTX FIFO 16x16",fc="white",ec=ORANGE,fs=8.3)
# observer
box(ax,7.55,5.55,1.70,2.15,"OBSERVER\nu_obs\ntrigger engine\nEDGE/PATTERN\nPULSE\ntimestamp ctr",fc="#fdf6e0",ec=GOLD,fs=8.3,bold=True)
# pin fabric
box(ax,2.85,2.45,4.35,1.35,"PIN FABRIC\nPDIR / PMASK / PMODE per pin\npush-pull . open-drain+PU . Hi-Z\n2-FF synchroniser (2-cycle latency)",fc=LIGHT,fs=8.2,bold=True)
# pins
for i in range(8):
    x=3.25+i*0.52
    wire(ax,[(x,2.45),(x,1.55)],color=ORANGE,arrow=False)
    dot(ax,x,1.55,ORANGE)
    ax.text(x,1.28,f"PIN{i}",ha="center",fontsize=7.3,weight="bold",color=NAVY)
ax.text(5,1.02,"uio[0..7] to target device / bus",ha="center",fontsize=7.8,color=GREY)
# host pins
wire(ax,[(0.90,7.95),(0.55,7.95)],color=ORANGE,arrow=False); ax.text(0.57,8.22,"HP_RX",ha="left",fontsize=7.3,color=NAVY)
wire(ax,[(0.90,7.25),(0.55,7.25)],color=ORANGE,arrow=False); ax.text(0.58,6.96,"HP_TX",ha="left",fontsize=7.3,color=NAVY)
# numbered dataflows (orthogonal)
# 1 fetch IMEM -> PC
wire(ax,[(2.02,9.55),(2.02,9.25),(3.95,9.25),(3.95,8.53)],color=TEAL); badge(ax,2.02,9.25,1)
# 2 decode -> GPR/ALU
wire(ax,[(5.65,7.75),(5.65,7.47)],color=TEAL); badge(ax,5.90,7.61,2)
wire(ax,[(4.85,7.01),(5.20,7.01)],color=TEAL,both=True)
# 3 DRAM window sreg -> dram
wire(ax,[(6.35,6.27),(6.35,9.25),(5.45,9.25),(5.45,9.55)],color=NAVY); badge(ax,6.62,8.45,3)
# 4 host load -> IMEM (left channel)
wire(ax,[(1.30,8.45),(1.30,9.55)],color=ORANGE); badge(ax,1.05,9.05,4)
# 5 host FIFOs <-> PE
wire(ax,[(2.45,5.92),(3.10,5.92)],color=ORANGE,both=True); badge(ax,2.77,6.18,5)
# 6 PE pin ops -> fabric
wire(ax,[(4.30,4.55),(4.30,3.80)],color=TEAL,both=True); badge(ax,4.05,4.18,6)
# 7 synchronised pins -> observer (right channel up)
wire(ax,[(7.20,3.15),(8.40,3.15),(8.40,5.55)],color=GOLD); badge(ax,8.40,4.35,7)
# 8 observer -> tmem
wire(ax,[(8.40,7.70),(8.40,9.55)],color=GOLD); badge(ax,8.65,8.65,8)
# 9 host RD_TRACE: observer left -> down/left channel to host port bottom
wire(ax,[(7.55,6.35),(7.35,6.35),(7.35,4.25),(2.65,4.25),(2.65,7.30),(2.45,7.30)],color=GOLD); badge(ax,3.40,4.25,9)
# 10 sreg config -> observer/pin fabric (from sreg bus right, down)
wire(ax,[(6.95,5.80),(7.55,5.80)],color=NAVY); badge(ax,7.25,6.05,10)
save(fig,"architecture.png")

# ---------- Execution / timing-contract diagram ----------
fig,ax=plt.subplots(figsize=(7.4,3.6)); ax.set_xlim(0,10); ax.set_ylim(0,4.9); ax.axis("off")
ax.text(5,4.62,"Single-cycle execution with programmed delay - where pin effects land",ha="center",fontsize=9.5,color=GREY)
rows=["clk","PC / fetch","execute","pins out","pins in (sync)"]
# draw cycle grid
for c in range(8):
    x=1.9+c*0.95
    ax.plot([x,x],[0.75,4.25],color="#d5e2ec",lw=0.8,zorder=1)
    ax.text(x+0.47,0.48,f"cycle {c}",ha="center",fontsize=7.3,color=GREY)
for r,lab in enumerate(rows):
    y=3.85-r*0.68
    ax.text(1.75,y,lab,ha="right",va="center",fontsize=8.3,weight="bold",color=NAVY)
# clk wave
xs=[];ys=[]
for c in range(8):
    x=1.9+c*0.95; xs+=[x,x+0.47,x+0.47,x+0.95]; ys+=[0,0,1,1]
ax.plot(xs,[3.68+0.34*v for v in ys],color=NAVY,lw=1.4)
def cell(r,c0,c1,text,fc,ec=TEAL):
    y=3.85-r*0.68
    ax.add_patch(Rectangle((1.92+c0*0.95,y-0.24),(c1-c0)*0.95-0.04,0.48,fc=fc,ec=ec,lw=1.0,zorder=3))
    ax.text(1.9+(c0+c1)/2*0.95,y,text,ha="center",va="center",fontsize=7.8,zorder=4)
cell(1,0,1,"fetch I0","#eaf2f8"); cell(1,1,4,"delay d=3 (pins stable)","white",GREY)
cell(1,4,5,"fetch I1","#eaf2f8"); cell(1,5,8,"SLEEP counts 1+3","white",GREY)
cell(2,0,1,"PSET","#e6f4f6"); cell(2,4,5,"SLEEP","#fdf6e0",GOLD)
cell(3,0,1,"old","white",GREY); cell(3,1,8,"NEW pin level committed at end of base cycle, held through delay","#e6f4f6")
cell(4,5,6,"2-FF","white",GREY); cell(4,6,7,"2-FF","white",GREY); cell(4,7,8,"PGET","#fdf6e0",GOLD)
save(fig,"execution.png")
print("done")
