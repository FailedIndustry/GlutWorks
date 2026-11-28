const main = document.querySelector("main");
const account = document.querySelector("#account");
const boards = {
  general: ["General", "Create topics here that don’t fit into any other existing category."],
  feedback: ["Site Feedback", "Discussion about this site, its organization, how it works, and how we can improve it."],
  announcements: ["Announcements", "Server news, updates and maintenance."],
  help: ["Player Help", "Questions about joining, controls and playing in the city."],
  community: ["Community & Events", "Arrange sessions and talk out of character."],
  bulletin: ["City Bulletin", "In-character notices for the city."]
};
const params = new URLSearchParams(location.search);
const el = (tag, text, cls) => {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (cls) node.className = cls;
  return node;
};
function link(text, href, cls) {
  const a = el("a", text, cls); a.href = href; return a;
}
function button(text, fn) {
  const b = el("button", text); b.type = "button";
  b.onclick = () => Promise.resolve().then(fn).catch(fail);
  return b;
}
function fail(e) {
  document.querySelector("#error")?.remove();
  const box = el("p", e.message || "Could not load the forum.", "error");
  box.id = "error"; box.setAttribute("role", "alert"); main.prepend(box);
}
async function json(url, options) {
  const res = await fetch(url, options);
  if (!res.ok) {
    const body = await res.json().catch(() => ({}));
    throw Error(body.error || (res.status === 401 ? "Your session expired. Sign in again." : "This page is unavailable."));
  }
  return res.json();
}
const config = await json("/config.json");
const origin = config.origin;
const redirect = origin + "/callback";
const session = sessionStorage;
let auth = JSON.parse(session.getItem("gw.auth") || "null");
if (auth && auth.expires < Date.now()) { auth = null; session.removeItem("gw.auth"); }
let staff = false;
function to64(arr) { return btoa(String.fromCharCode(...arr)).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,""); }
async function signin(signup = false) {
  const verifier = to64(crypto.getRandomValues(new Uint8Array(48)));
  const state = crypto.randomUUID();
  session.setItem("gw.login", JSON.stringify({verifier,state,back:location.pathname + location.search}));
  const challenge = to64(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
  const query = new URLSearchParams({client_id:config.client,redirect_uri:redirect,response_type:"code",
    scope:"openid email profile",state,code_challenge:challenge,code_challenge_method:"S256"});
  location.assign(config.auth + (signup ? "/signup?" : "/oauth2/authorize?") + query);
}
async function callback() {
  const req = JSON.parse(session.getItem("gw.login") || "null");
  session.removeItem("gw.login");
  if (!req || req.state !== params.get("state") || !params.has("code")) throw Error("Sign-in could not be confirmed. Please try again.");
  const token = await json(config.auth+"/oauth2/token",{method:"POST",body:new URLSearchParams({
    grant_type:"authorization_code",client_id:config.client,redirect_uri:redirect,code:params.get("code"),code_verifier:req.verifier})});
  session.setItem("gw.auth",JSON.stringify({token:token.access_token,expires:Date.now()+token.expires_in*1000}));
  location.replace(req.back.startsWith("/") && !req.back.startsWith("//") ? req.back : "/");
}
function api(path, data) {
  const options = {headers:{Authorization:"Bearer "+auth.token}};
  if (data) Object.assign(options,{method:"POST",body:JSON.stringify(data),headers:{...options.headers,"Content-Type":"application/json"}});
  return json("/api/"+path,options);
}
function heading(title, desc) {
  document.title = title+" · GlutWorks"; main.replaceChildren(el("h1",title));
  if (desc) main.append(el("p",desc));
}
function row(name, desc, href) {
  const a = link("",href,"row"); a.append(el("strong",name),el("span",desc,"meta")); main.append(a);
}
function paging(page,total,href) {
  if (total <= 1) return;
  const nav=el("div",undefined,"actions");
  if (page>1) nav.append(link("Previous",href(page-1)));
  nav.append(el("span",`Page ${page} of ${total}`));
  if(page<total) nav.append(link("Next",href(page+1)));
  main.append(nav);
}
function topicUrl(id,privateCase=false,page=1) { return `/${privateCase?"case":"topic"}?id=${encodeURIComponent(id)}&page=${page}`; }
function topics(list,privateCase=false) {
  for(const t of list) row(t.title,`${t.locked?"Closed · ":""}${t.count} post${t.count===1?"":"s"} · ${new Date(t.created).toLocaleDateString()}`,topicUrl(t.id,privateCase));
}
const guides = {
  start: ["Start Here", [
    ["Contact staff", "/contact-staff"],
    ["Required Steam Workshop addons", "/workshop"],
    ["Play GlutWorks", "/play"]
  ]],
  guide: ["Handbook", [["Player handbook", "/handbook"]]]
};
const categoryOrder = ["start", "guide", "general", "feedback", "announcements", "help", "community", "bulletin"];
const categoryName = key => (guides[key] || boards[key])[0];
const categoryUrl = key => "/board?id=" + key;
const mobile = matchMedia("(max-width: 700px)");

function mark(key) {
  const dot = el("i", undefined, "dot " + key);
  dot.setAttribute("aria-hidden", "true");
  return dot;
}

function categoryLink(key) {
  const a = link(categoryName(key), categoryUrl(key), "badge");
  a.prepend(mark(key));
  return a;
}

function controls(current, category) {
  const bar = el("nav", undefined, "controls");
  bar.setAttribute("aria-label", "Browse topics");
  const select = el("select");
  select.setAttribute("aria-label", "Browse categories");
  select.add(new Option("Categories", "/"));
  for (const key of categoryOrder) select.add(new Option(categoryName(key), categoryUrl(key)));
  select.value = category ? categoryUrl(category) : "/";
  select.onchange = () => location.assign(select.value);
  bar.append(select);
  for (const [title, url] of [["Latest", "/?view=latest"], ["Categories", "/"]]) {
    const tab = link(title, url, "tab");
    if (title === current) tab.setAttribute("aria-current", "page");
    bar.append(tab);
  }
  main.append(bar);
}

async function recent(key) {
  const {count} = await json(`/data/b/${key}/index.json`);
  if (!count) return {count, topics: []};
  const last = Math.ceil(count / 20);
  const pages = [last];
  if (last > 1 && count % 20) pages.push(last - 1);
  const results = await Promise.all(pages.map(page => json(`/data/b/${key}/${page}.json`)));
  return {count, topics: results.flatMap(result => result.topics).slice(0, 20)};
}

function mobileLinks(target, entries, count) {
  target.replaceChildren();
  entries.slice(0, 3).forEach(([title, url]) => target.append(link(title, url)));
  target.append(el("small", count + " total"));
}

async function directory() {
  document.title = "Categories · GlutWorks";
  main.replaceChildren();
  controls("Categories");
  const grid = el("div", undefined, "grid");
  main.append(grid);
  const cards = [];
  for (const key of categoryOrder) {
    const card = el("section", undefined, "cat " + key);
    const a = link("", categoryUrl(key));
    const title = el("strong", categoryName(key));
    title.prepend(mark(key));
    a.append(title);
    if (["general", "feedback"].includes(key)) a.append(el("p", boards[key][1]));
    const summaries = el("div", undefined, "mobile-topics");
    card.append(a, summaries);
    grid.append(card);
    cards.push({key, card});
    if (guides[key]) {
      mobileLinks(summaries, guides[key][1], guides[key][1].length);
    } else {
      const fill = () => recent(key).then(({topics, count}) =>
        mobileLinks(summaries, topics.map(t => [t.title, topicUrl(t.id)]), count)
      ).catch(() => summaries.replaceChildren(link("View topics", categoryUrl(key))));
      if (mobile.matches) fill();
      else mobile.addEventListener("change", function load(event) {
        if (event.matches) { mobile.removeEventListener("change", load); fill(); }
      });
    }
  }
  const search = document.querySelector("#search");
  const results = el("div");
  const status = el("p");
  status.setAttribute("role", "status");
  main.append(results, status);
  search.oninput = () => {
    const query = search.value.trim().toLowerCase();
    results.replaceChildren();
    let matches = 0;
    for (const {key, card} of cards) {
      card.hidden = !categoryName(key).toLowerCase().includes(query);
      if (!card.hidden) matches++;
    }
    if (query) {
      for (const [, entries] of Object.values(guides)) {
        for (const [name, url] of entries) {
          if (name.toLowerCase().includes(query)) { results.append(link(name, url, "row")); matches++; }
        }
      }
    }
    status.textContent = query && !matches ? "No matching categories or guides." : "";
  };
}

async function latest() {
  heading("Latest topics");
  controls("Latest");
  const groups = await Promise.all(Object.keys(boards).map(recent));
  const entries = groups.flatMap(group => group.topics).sort((a,b) => b.created.localeCompare(a.created));
  if (entries.length) topics(entries.slice(0,20));
  else main.append(el("p", "No topics yet."));
}

function post(author, time, role) {
  const article = el("article", undefined, "post");
  const avatar = el("span", author.trim().slice(0,1).toUpperCase(), "avatar");
  avatar.setAttribute("aria-hidden", "true");
  const body = el("div");
  const byline = el("header", author, "byline");
  if (role) byline.append(el("small", role));
  if (time) {
    const stamp = el("small", new Date(time).toLocaleString());
    byline.append(stamp);
  }
  body.append(byline);
  article.append(avatar, body);
  main.append(article);
  return body;
}

function guide(title, key) {
  heading(title);
  main.append(categoryLink(key));
  return post("GlutWorks", null);
}

function relatedGuides() {
  const section = el("section", undefined, "related");
  section.append(el("h2", "More topics"));
  for (const [key, [, entries]] of Object.entries(guides)) {
    for (const [name, url] of entries) {
      if (url === location.pathname) continue;
      const item = link("", url, "related-topic");
      item.append(el("span", name), el("small", categoryName(key)));
      section.append(item);
    }
  }
  main.append(section);
}

function shell(path) {
  const home = path === "/" && params.get("view") !== "latest";
  document.querySelector(".welcome").hidden = !home;
  const menu = document.querySelector("#menu");
  function syncMenu() {
    menu.setAttribute("aria-expanded", String(mobile.matches
      ? document.body.classList.contains("mobile-open") : !document.body.classList.contains("sidebar-closed")));
  }
  menu.onclick = () => {
    document.body.classList.toggle(mobile.matches ? "mobile-open" : "sidebar-closed");
    syncMenu();
  };
  document.addEventListener("keydown", e => {
    if (e.key === "Escape" && document.body.classList.contains("mobile-open")) {
      document.body.classList.remove("mobile-open");
      syncMenu(); menu.focus();
    }
  });
  mobile.addEventListener("change", syncMenu);
  syncMenu();
  const find = link("Search", "/?search=1", "mobile-search");
  document.querySelector(".top-inner").append(find);
  if (home && params.has("search")) {
    document.body.classList.add("show-search");
    document.querySelector("#search").focus();
  }
  const active = [...document.querySelectorAll("aside a, .gw-links a")].find(a =>
    a.getAttribute("href") === path + location.search);
  if (active) active.setAttribute("aria-current", "page");
}

async function boardPage() {
  const key=params.get("id");
  if (!categoryOrder.includes(key)) throw Error("Unknown board.");
  heading(categoryName(key));
  controls(null, key);
  if (Object.hasOwn(guides, key)) {
    for (const [title, url] of guides[key][1]) main.append(link(title, url, "row"));
    return;
  }
  main.append(el("p", boards[key][1]));
  if (key!=="announcements" || staff) main.append(auth ? link("New topic","/new?board="+key,"button"):button("Sign in to post",signin));
  const idx=await json(`/data/b/${key}/index.json`);
  if(!idx?.count) {main.append(el("p","No topics yet."));return;}
  const max=Math.ceil(idx.count/20), page=Math.min(max,Math.max(1,Number(params.get("page"))||max));
  topics((await json(`/data/b/${key}/${page}.json`)).topics);
  paging(page,max,p=>`/board?id=${key}&page=${p}`);
}
function input(form,label,tag,key,max) {
  const field=el(tag), holder=el("label",label); field.name=key; field.required=true;
  if(max) field.maxLength=max; holder.append(field); form.append(holder); return field;
}
function compose(board,tid) {
  if(!auth){main.append(button("Sign in to post",signin));return;}
  const form=el("form"), privateCase=["report","appeal"].includes(board);
  if(!tid) input(form,"Title","input","title",100);
  const name=input(form,"Display name","input","name",40); name.value=localStorage.getItem("gw.name")||"";
  input(form,tid?"Reply":privateCase?"What would you like staff to review?":"Post","textarea","body",8000);
  let image;
  if(privateCase){image=input(form,"Screenshot (optional, PNG or JPEG, up to 1 MiB)","input","file");
    image.type="file";image.accept="image/jpeg,image/png";image.required=false;}
  const send=el("button",tid?"Post reply":privateCase?"Send to staff":"Publish topic");
  form.append(send); main.append(form);
  let submission;
  form.addEventListener("input",()=>submission=null);
  form.onsubmit=async e=>{
    e.preventDefault();send.disabled=true;
    try{
      const data={board,name:name.value.trim(),body:form.elements.body.value,title:form.elements.title?.value,
        request:submission ||= crypto.randomUUID().replaceAll("-","")};
      if(image?.files[0]){const f=image.files[0];if(f.size>1048576) throw Error("Choose a screenshot under 1 MiB.");
        data.image=await new Promise((ok,bad)=>{const r=new FileReader();r.onload=()=>ok(r.result.split(",")[1]);r.onerror=bad;r.readAsDataURL(f);});}
      const result=await api(tid?"topics/"+tid+"/reply":"topics",data);
      localStorage.setItem("gw.name",data.name);
      // Load the author's acknowledged write from the authenticated origin once, before CDN expiry.
      session.setItem("gw.fresh",result.id);
      location.assign(topicUrl(result.id,privateCase));
    }catch(err){fail(err);send.disabled=false;}
  };
}
async function discussion(privateCase) {
  const id=params.get("id");if(!/^[a-f0-9]{32}$/.test(id))throw Error("Unknown topic.");
  if(privateCase&&!auth){heading("Private case");main.append(button("Sign in",signin));return;}
  let page=Math.max(1,parseInt(params.get("page"))||1), data;
  const fresh=auth && session.getItem("gw.fresh")===id;
  if(fresh) session.removeItem("gw.fresh");
  if(privateCase||fresh){data=await api(`topics/${id}?page=${page}`);
    if(fresh && data.count>20){page=Math.ceil(data.count/20);data=await api(`topics/${id}?page=${page}`);}}
  else{data=await json(`/data/t/${id}/index.json`);data.posts=(await json(`/data/t/${id}/${page}.json`)).posts;}
  heading(data.title);
  main.append(privateCase ? link("Private cases", "/contact-staff", "badge") : categoryLink(data.board));
  async function moderate(command,number){await api("topics/"+id+"/moderate",{command,number});session.setItem("gw.fresh",id);location.reload();}
  for(const p of data.posts){
    const a=post(p.name,p.created,p.staff?"Moderator":"");
    a.append(el("div",p.body,"text"));
    if(p.attachment) a.append(link("Download screenshot",p.attachment));
    if(staff) a.append(button("Remove post",()=>{if(confirm("Remove this post from view?"))return moderate("remove",p.number);}));
  }
  paging(page,Math.ceil(data.count/20),p=>topicUrl(id,privateCase,p));
  if(staff)main.append(button(data.locked?"Reopen":"Close discussion",()=>moderate(data.locked?"unlock":"lock")));
  if(!data.locked)compose(data.board,id);else main.append(el("p","This discussion is closed."));
}
async function view() {
  if(location.pathname==="/callback"){await callback();return;}
  account.textContent=auth?"Log Out":"Log In";
  const signup = document.querySelector("#signup");
  signup.hidden = !!auth;
  signup.onclick = () => signin(true).catch(fail);
  account.onclick=auth?()=>{session.removeItem("gw.auth");location.assign(config.auth+"/logout?"+new URLSearchParams({client_id:config.client,logout_uri:origin+"/"}));}:()=>signin().catch(fail);
  if(auth){
    // This controls button visibility. The API independently authorizes every action.
    const payload=auth.token.split(".")[1].replaceAll("-","+").replaceAll("_","/");
    staff=(JSON.parse(atob(payload))["cognito:groups"] || []).includes("moderators");
  }
  const path=location.pathname;
  shell(path);
  if(path==="/board")return boardPage();
  if(path==="/topic"||path==="/case") return discussion(path==="/case");
  if(path==="/new"){
    const board=params.get("board"), title=boards[board]?.[0]||({report:"File a private report",appeal:"Appeal a decision"})[board];
    if(!title)throw Error("Unknown board.");heading(title);compose(board);return;
  }
  if(path==="/contact-staff"){
    const body=guide("Contact staff", "start");
    const actions=el("p");
    actions.append(link("File a private report", "/new?board=report"), " · ", link("Appeal a decision", "/new?board=appeal"));
    body.append(actions, el("p","Sign in or create a forum account to send your message to the moderation team. Include the time, your character name and what you would like reviewed. Staff will reply in the same conversation."),
      el("p","Attach relevant screenshots to your private case. For an appeal, ask for review by a moderator outside the original decision."));
    if(!auth){main.append(button("Sign in to view your cases",signin));return;}
    main.append(el("h2",staff?"Staff inbox":"Your cases"));
    const list=await api("cases?before="+encodeURIComponent(params.get("before")||"~"));
    topics(list.topics,true);if(!list.topics.length)main.append(el("p","No cases to show."));
    if(list.before)main.append(link("Older cases","/contact-staff?before="+encodeURIComponent(list.before)));return;
  }
  if(path==="/workshop"){const body=guide("Required Steam Workshop addons","start");
    body.append(el("p","Subscribe to these addons in Steam before joining GlutWorks."));
    const list=el("ul");for(const item of config.addons){const li=el("li");li.append(link(item.title,"https://steamcommunity.com/sharedfiles/filedetails/?id="+item.id));list.append(li);}body.append(list);relatedGuides();return;}
  if(path==="/handbook"||path==="/play"){
    const body=guide(path==="/play"?"Play GlutWorks":"Player handbook", path==="/play"?"start":"guide");
    const article=el("div");article.innerHTML=config.pages[path.slice(1)];body.append(article);relatedGuides();return;
  }
  if (params.get("view") === "latest") return latest();
  return directory();
}
view().catch(fail);
