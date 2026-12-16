// Runs the rotation code taken straight from the web dashboard (index4.html) and saves
// its answers, so the Swift tests can prove the iPhone app picks the same people.
// Usage: TZ=Europe/Amsterdam node tools/make-rotation-fixture.js path/to/index4.html
const fs = require("fs"), vm = require("vm"), path = require("path");
const html = fs.readFileSync(process.argv[2], "utf8");
const wanted = ["localDate","iso","dayDiff","duty","dueSundayFor","dutyFor","kStart","activeGroupsOf",
  "kitchenGroups","kitchenDueByIndex","kitchenPeriodByIndex","kitchenPeriodFor"];
let code = "";
for (const name of wanted) {
  const at = html.indexOf("function " + name + "(");
  if (at < 0) throw new Error("missing " + name);
  let i = html.indexOf("{", at), depth = 0;
  for (;; i++) { if (html[i] === "{") depth++; if (html[i] === "}" && --depth === 0) break; }
  code += html.slice(at, i + 1) + "\n";
}
const scenarios = [
  { ids:[0,1,2,3,4,5,6], start:"2026-09-13", overrides:{"2026-12-20":5,"2027-01-03":99},
    kitchen:{intervalWeeks:1,startDate:"",groups:[{id:1,members:[0,1]},{id:2,members:[2,3]},{id:3,members:[4,5,6]}]} },
  { ids:[4,0,9], start:"2026-10-25", overrides:{},
    kitchen:{intervalWeeks:2,startDate:"2026-11-01",groups:[{id:7,members:[0]},{id:8,members:[77]},{id:9,members:[9,4]}]} },
  { ids:[3], start:"2027-03-28", overrides:{}, kitchen:{intervalWeeks:3,startDate:"2027-04-04",groups:[]} },
];
const out = scenarios.map(s => {
  const ctx = { ids:s.ids, names:s.ids.map(i=>"P"+i), start:s.start, kitchen:s.kitchen,
    dutyOverrides:Object.fromEntries(Object.entries(s.overrides).map(([k,v])=>[k,{personIndex:v}])), Math, Number, String, Date };
  vm.createContext(ctx); vm.runInContext(code, ctx);
  const days = [];
  for (let n = 0; n < 420; n += 1) {
    const d = ctx.iso(new Date(2026, 7, 1 + n)), k = ctx.kitchenPeriodFor(d);
    days.push({ day:d, due:ctx.dueSundayFor(d), trash:ctx.dutyFor(d),
      kitchenDue:k ? k.due : null, kitchenGroup:k ? k.group.id : null, kitchenMembers:k ? k.group.members : null });
  }
  return { ...s, days };
});
fs.writeFileSync(path.join(__dirname, "../Core/Tests/ChoreCoreTests/Fixtures/rotation.json"), JSON.stringify(out));
console.log("wrote", out.reduce((a,s)=>a+s.days.length,0), "days");
