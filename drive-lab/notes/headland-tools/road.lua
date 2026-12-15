package.path="lua/?.lua;tests/?.lua;"..package.path
local Lab=require("Lab"); dofile("notes/headland-tools/inspect.lua"); if os.getenv("EXTRA") then dofile(os.getenv("EXTRA")) end
local a,l,n=tonumber(arg[1]),tonumber(arg[2]),tonumber(arg[3]); local unload=tonumber(arg[4] or 60)
local vs={{name="H",vehicle="chopper",headerWidth=7.5,speed=10/3.6}}
for i=1,n do vs[1+i]={name=string.char(64+i),vehicle="rig",tractor="fendt1050",trailer="cargos750",beside={of="H"}} end
local RT=require("team.RowTeam"); local up=RT.update; local last; local stood=0; local dbg=os.getenv("DBG"); local nextT=0
function RT:update(f,dt) TEAM=self; INSPECT(self); local a,b=up(self,f,dt); if math.abs(self.chopper.speed)<0.01 and not self.over then stood=stood+dt end
 if self.row~=last then last=self.row; io.write(string.format("row %d (round %s) t=%.0f fills %s\n",last,tostring(self.rows.rows[last].pass.round),self.time,table.concat((function() local o={} for k=1,#self.rigs do o[k]=string.format("%s %.2f",self:doing(k),f[k]) end return o end)(),", "))) end
 if dbg and self.time>=nextT and self.time>=tonumber(dbg) and self.time<tonumber(os.getenv("DBGTO") or 1e9) then nextT=self.time+tonumber(os.getenv("DBGS") or 2)
  io.write(string.format("%.1f H %.1f,%.1f y%.0f v%.1f cap%.1f row%d %s",self.time,self.chopper.x,self.chopper.z,math.deg(self.chopper.yaw),self.chopper.speed,a,self.row,self.beside and "beside" or self.turning and "turning" or "-"))
  for k,v in ipairs(self.rigs) do io.write(string.format(" | %s %s %.1f,%.1f y%.0f v%.1f may%.1f f%.2f",string.char(64+k),self:doing(k),v.x,v.z,math.deg(v.yaw),v.speed,b[k] or -1,f[k])) end io.write(" ",tostring(self.stuck or ""),"\n") end
 return a,b end
-- as tests/test_silo_by_road.lua
local place,off=BY,nil
local field={pattern="spiral",across=a,length=l,width=7.5,strip=4,roundsCut=0,litresPerSquareMetre=10,unload=unload,silo="Silage-1",openAround=os.getenv("OPEN")~="0" and tonumber(os.getenv("OPEN") or 20) or nil,at={x=1056.25+3.75-3.75, z=-1464.5-22.5+22.5-0, yaw=0}}
if arg[5] then field.at={x=tonumber(arg[5]),z=tonumber(arg[6]),yaw=tonumber(arg[7] or 0)} end
local r=Lab.runMany({network="networks/savegame3-snapshot.xml",field=field,vehicles=vs,maxTime=9000},{stuckTime=240})
print(string.format("road %dx%d %d: time %.0f finished %s harvested %.4f driven %.1f outside %.2f stood %.0f gate %.0f,%.0f y%.0f road %s",a,l,n,r.time,tostring(r.finished),r.field.harvested,r.field.drivenDown,r.field.outside,stood,r.field.gate.x,r.field.gate.z,math.deg(r.field.gate.yaw),tostring(r.field.gate.road)))
for i,x in ipairs(r.failures) do if i<=12 then print("  ",x) end end
for _,b in ipairs(r.metrics.breaches) do print("   breach",b.vehicle,b.t,b.gap,b.required,"ahead",b.ahead,b.x,b.z) end
for _,v in ipairs(r.vehicles) do local m=v.metrics.beside; if m then print("  ",v.name,"loaded",m.loaded,"trips",m.trips,"lost",m.lost,"waited",m.waited) end end
