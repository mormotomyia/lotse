-- luajit run.lua across length side unloaders [rows] [pattern] [tractor trailer]
package.path="lua/?.lua;tests/?.lua;"..package.path
local Lab=require("Lab"); dofile("notes/headland-tools/inspect.lua"); if os.getenv("EXTRA") then dofile(os.getenv("EXTRA")) end
local a,l,side,n=tonumber(arg[1]),tonumber(arg[2]),arg[3],tonumber(arg[4])
local rows=tonumber(arg[5] or ""); local pattern=arg[6] or "spiral"
local x1=3.75; local x0=x1-a; local mx,mz=(x0+x1)/2,l/2
local gate=side=="near" and {x=mx,z=-4,yaw=math.pi} or side=="far" and {x=mx,z=l+4,yaw=0} or side=="left" and {x=x1+4,z=mz,yaw=math.pi/2} or {x=x0-4,z=mz,yaw=-math.pi/2}
local vs={{name="H",vehicle="chopper",headerWidth=7.5,speed=10/3.6}}
for i=1,n do vs[1+i]={name=string.char(64+i),vehicle="rig",tractor=arg[7] or "fendt1050",trailer=arg[8] or "cargos750",beside={of="H"}} end
local c0=os.clock()
local RT=require("team.RowTeam"); local up=RT.update; local last,rowAt=nil,{}; TEAM=nil
local dbg=os.getenv("DBG"); local nextT=0
local stood=0
function RT:update(f,dt) TEAM=self; INSPECT(self); local a,b=up(self,f,dt)
 if math.abs(self.chopper.speed)<0.01 and not self.over then stood=stood+dt end
 if self.row~=last then last=self.row; rowAt[last]=self.time; io.write(string.format("row %d (round %s) t=%.0f fills %s\n",last,tostring(self.rows.rows[last].pass.round),self.time,table.concat((function() local o={} for k=1,#self.rigs do o[k]=string.format("%s %.2f",self:doing(k),f[k]) end return o end)(),", "))) end
 if dbg and self.time>=nextT and self.time>=tonumber(dbg) and self.time<tonumber(os.getenv("DBGTO") or 1e9) then nextT=self.time+tonumber(os.getenv("DBGS") or 2); local r=self.rows.rows[self.row]
  io.write(string.format("%.1f H %.1f,%.1f y%.0f v%.1f cap%.1f row%d %s sec%d %s",self.time,self.chopper.x,self.chopper.z,math.deg(self.chopper.yaw),self.chopper.speed,a,self.row,self.beside and "beside" or self.turning and "turning" or "-",self.chopperDriver:sectionIndex(),self.thinks and "thinks" or "")); io.write(string.format(" pl%s od%s halts%s turning%s fol%s ch%s sec%s fill%.4f full%s bf%s", tostring(self.planned[self.row]), tostring(self.outdated), tostring(self.halts), tostring(self.turning), tostring(next(self.followers)), r.change and string.format("%s>%s@%s/%s",tostring(r.change.from),tostring(r.change.to),tostring(r.change.at),tostring(r.change.now)) or "-", tostring(self.second), self.lead and f[self.lead] or -1, tostring(self.lead and self:isFullNow(self.row, self.cut)), tostring(r.bendFrom))); if self.thinks then io.write(string.format(" job units %d done %s n %d", self.thinks.job.units, tostring(self.thinks.job.done), #self.pool.thinking.jobs)) end
  for k,v in ipairs(self.rigs) do io.write(string.format(" | %s %s %.1f,%.1f y%.0f v%.1f may%.1f f%.2f",string.char(64+k),self:doing(k),v.x,v.z,math.deg(v.yaw),v.speed,b[k] or -1,f[k])) end
  if self.team[self.row] then io.write(string.format(" behind %.2f reached %s",self.team[self.row].behind or 0,tostring(self.team[self.row].reached))) end
  io.write(" ",tostring(self.stuck or ""),"\n") end
 return a,b end
local f={pattern=pattern,across=a,length=l,width=7.5,strip=4,roundsCut=0,litresPerSquareMetre=10,gate=gate,rows=rows,unload=tonumber(os.getenv("UNLOAD") or 20),openAround=os.getenv("OPEN")~="0" and tonumber(os.getenv("OPEN") or 20) or nil}
if os.getenv("CUT") then f.roundsCut=nil; f.headland=22.5; f.across=a-45; f.length=l-45; local s=22.5; gate.x=gate.x-s; gate.z=gate.z-s
 local x1=3.75; local x0=x1-f.across; local mx,mz=(x0+x1)/2,f.length/2; gate=side=="near" and {x=mx,z=-26.5,yaw=math.pi} or side=="far" and {x=mx,z=f.length+26.5,yaw=0} or side=="left" and {x=x1+26.5,z=mz,yaw=math.pi/2} or {x=x0-26.5,z=mz,yaw=-math.pi/2}; f.gate=gate end
local r=Lab.runMany({field=f,vehicles=vs,maxTime=tonumber(os.getenv("MAXT") or 9000)},{stuckTime=tonumber(os.getenv("STUCK") or 90)})
print(string.format("%dx%d %s %d: time %.0f finished %s harvested %.4f driven %.1f outside %.2f stood %.0f cpu %.0f rounds %s",a,l,side,n,r.time,tostring(r.finished),r.field.harvested,r.field.drivenDown,r.field.outside,stood,os.clock()-c0,tostring(r.field.rounds)))
for i,x in ipairs(r.failures) do if i<=12 then print("  ",x) end end
for _,b in ipairs(r.metrics.breaches) do print("   breach",b.vehicle,b.t,b.gap,b.required,"ahead",b.ahead,b.x,b.z) end
for _,v in ipairs(r.vehicles) do local m=v.metrics.beside; if m then print("  ",v.name,"loaded",m.loaded,"trips",m.trips,"lost",m.lost,"waited",m.waited) end end
