local CF=require("world.CropField"); local new=CF.new
CF.new=function(...) local c=new(...); CROP=c; return c end
local seen={}
function INSPECT(self)
  local t=self.time
  for k=0,#self.rigs do local v=k==0 and self.chopper or self.rigs[k]
    for b,box in ipairs(v:outline()) do if not(k==0 and b==2) then
      local n=0; local cx,cz
      CROP:each(box,function(q) if not CROP.cut[q] then n=n+1; local i=math.floor(q/CROP.nz); cx,cz=CROP.left-(i+.5)*.5,(q%CROP.nz+.5)*.5 end end)
      local key="m"..k..b
      if n>0 and (seen[key] or -9)<t-3 then seen[key]=t; io.write(string.format("   MAIZE t=%.1f %s box%d n=%d at %.1f,%.1f veh %.1f,%.1f y%.0f row%d\n",t,k==0 and "H" or string.char(64+k),b,n,cx,cz,v.x,v.z,math.deg(v.yaw),self.row)) end
      local fx,fz=math.sin(box.yaw),math.cos(box.yaw)
      for _,c in ipairs{{box.front,1},{box.front,-1},{-box.rear,1},{-box.rear,-1}} do
        local x,z=box.x+fx*c[1]+fz*c[2]*box.width/2, box.z+fz*c[1]-fx*c[2]*box.width/2
        local o=CROP:outside(x,z); key="o"..k..b
        if o>4 and not os.getenv('ROAD') and (seen[key] or -9)<t-3 then seen[key]=t; io.write(string.format("   OUT t=%.1f %s box%d %.2f at %.1f,%.1f veh %.1f,%.1f y%.0f row%d\n",t,k==0 and "H" or string.char(64+k),b,o,x,z,v.x,v.z,math.deg(v.yaw),self.row)) end
      end
    end end
  end
end
local Rows=require("team.Rows")
if os.getenv("WHY") then
local turn=Rows.turn
Rows.turn=function(self,i,q) local ok,why,off=turn(self,i,q); if not ok then local c=q.change; print(string.format("      turn row %d try %s crew %s,%s change %s at %s now %s ahead %s: %s",i,tostring(q.try),tostring(q.crew[1]),tostring(q.crew[2]),c and c.from.."->"..tostring(c.to) or "-",tostring(c and c.at),tostring(c and c.now),tostring(q.ahead),tostring(why))) end return ok,why,off end
local leave=Rows.leave
Rows.leave=function(self,k,i,along,aside,st,lane,ahead,wo,most,more) local ok,why,out=leave(self,k,i,along,aside,st,lane,ahead,wo,most,more); if not ok then print(string.format("      leave k%d row %d along %.1f aside %.1f ahead %s standing %s lane %s",k,i,along,aside,tostring(ahead),st and string.format("%.0f %.0f %.0f %.0f",st.x0,st.x1,st.z0,st.z1) or "-",lane and string.format("%.0f,%.0f %.0f,%.0f",lane[1].x,lane[1].z,lane[3].x,lane[3].z) or "-")) end return ok,why,out end
end
if os.getenv("THR") then local rt=Rows.roundThrough
Rows.roundThrough=function(self,i,k,first,atPipe,fill,here) local ok,why=rt(self,i,k,first,atPipe,fill,here); local n=self.rows[i+1]; local b=n.bends[k]
 print(string.format("      through row %d k%d first %s atPipe %s fill %.2f -> %s: r %.1f wide %.1f stands %.1f (along %.1f) rigEnd %s bendFrom %s enters %s rigStart %s L %.1f workTo %.1f",i,k,tostring(first),tostring(atPipe),fill,ok and "ok" or why,b and b.radius or 0,b and b.wide or 0,b and b.stands or 0,b and b.stands+self.rows[i].length+self.rows[i].vNext or 0,tostring(self.rows[i].rigEnd),tostring(self.rows[i].bendFrom),tostring(n.enters[k]),tostring(n.rigStart),self.rows[i].length,self.rows[i].workTo)) return ok,why end end
if os.getenv("ALONE") then local A=require("team.Alone"); local sp=A.speed; local n=0
A.speed=function(crew,i,along) local v=sp(crew,i,along); local c=crew.called; n=n+1; if n%20==0 then local r=crew.rows.rows[c.row]; print(string.format("      alone k%d row %d along %.1f waits %s stale %s enters %s here %s v %.1f lead %s turning %s stuck %s",c.k,c.row,c.along,tostring(c.waits),tostring(c.stale),tostring(r.enters[c.k]),r.enters[c.k] and string.format("%.1f",crew:alongRow(c.k,c.row)) or "-",v,tostring(crew.lead),tostring(crew.turning),tostring(crew.stuck))) end return v end end
for k,v in (os.getenv("ROWS") or ""):gmatch("(%w+)=([%-%.%d]+)") do Rows.DEFAULTS[k]=tonumber(v) end
if os.getenv("WB") then local wb=Rows.wayBack
Rows.wayBack=function(self,k,i,along,st,waits,others) local w,met=wb(self,k,i,along,st,waits,others); local r,c=1,0 if self.atRow then r,c=self.atRow() end print(string.format("      wayBack k%d row %d along %.1f waits %s now row %d cut %.1f -> %s",k,i,along,tostring(waits),r,c,w and string.format("%.0f s",w.seconds) or "none met "..tostring(met))) return w,met end end
if os.getenv("OFF") then local R=require("team.Round"); local off=R.off
R.off=function(rig,q) local p,l,s,t=off(rig,q); if q.gate.yard then print(string.format("      outward from %.1f,%.1f y%.0f edge %.0f %.0f %.0f %.0f gate %.1f,%.1f lanes %s around %d -> %s",q.from.x,q.from.z,math.deg(q.from.yaw),q.edge.x0,q.edge.x1,q.edge.z0,q.edge.z1,q.gate.x,q.gate.z,table.concat(q.oneWay,","),#(q.around or {}),p and string.format("%.0f m",l) or "none")) end return p,l,s,t end end
if os.getenv("OFFP") then local R=require("team.Round"); local off=R.off
R.off=function(rig,q) if q.gate.yard then local s=q.standing; print(string.format("        standing %s",s and string.format("%.1f %.1f %.1f %.1f",s.x0,s.x1,s.z0,s.z1) or "-")); for _,p in ipairs(q.around or {}) do local a,b,c,d=1e9,-1e9,1e9,-1e9; for _,v in ipairs(p) do a=math.min(a,v.x);b=math.max(b,v.x);c=math.min(c,v.z);d=math.max(d,v.z) end print(string.format("        around x %.1f..%.1f z %.1f..%.1f",a,b,c,d)) end; if TEAM then print(string.format("        chopper %.1f,%.1f",TEAM.chopper.x,TEAM.chopper.z)) end end return off(rig,q) end end
