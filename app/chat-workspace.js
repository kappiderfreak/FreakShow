(function (root, factory) {
  'use strict';
  var api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.FreakShowChat = api;
}(typeof window !== 'undefined' ? window : this, function () {
  'use strict';
  var platforms = ['twitch', 'youtube', 'kick'];
  var events = {
    Follow:'follow', Sub:'subscription', ReSub:'subscription', Subscription:'subscription', Resubscription:'subscription',
    GiftSub:'gift', GiftBomb:'gift', GiftSubscription:'gift', MassGiftSubscription:'gift', Raid:'raid', Cheer:'cheer',
    RewardRedemption:'reward', NewSubscriber:'follow', NewSponsor:'subscription', MemberMileStone:'subscription',
    MembershipGift:'gift', GiftMembershipReceived:'gift', SuperChat:'donation', SuperSticker:'donation',
    JewelsGifted:'gift', KicksGifted:'gift', UserBanned:'ban', UserTimedOut:'timeout', UserTimedout:'timeout',
    SharedChatUserTimedout:'timeout', SharedChatUserBanned:'ban'
  };
  function str(value, max) { return typeof value === 'string' || typeof value === 'number' ? String(value).slice(0, max || 8000) : ''; }
  function first() { for (var i=0;i<arguments.length;i++) { var s=str(arguments[i]); if(s)return s; } return ''; }
  function object(v) { return v && typeof v === 'object' && !Array.isArray(v) ? v : {}; }
  function safeImage(value) {
    try { var u=new URL(str(value,2048)); return u.protocol === 'https:' && !u.username && !u.password ? u.href : ''; } catch(e) { return ''; }
  }
  function number(v, fallback, min, max) { var n=Number(v); return Math.max(min,Math.min(max,Number.isFinite(n)?n:fallback)); }
  function settings(raw) {
    raw=object(raw);
    var ignored=Array.isArray(raw.ignored)?raw.ignored:str(raw.ignored).split(',');
    return {enabled:raw.enabled===true,limit:Math.round(number(raw.limit==null?300:raw.limit,300,50,1000)),
      platforms:Array.isArray(raw.platforms)?platforms.filter(function(p){return raw.platforms.indexOf(p)!==-1;}):platforms.slice(),
      showEvents:raw.showEvents!==false,hideCommands:raw.hideCommands===true,showTimes:raw.showTimes!==false,
      showAvatars:raw.showAvatars===true,showBadges:raw.showBadges!==false,nameColors:raw.nameColors===true,
      fontSize:number(raw.fontSize==null?16:raw.fontSize,16,12,32),
      ignored:ignored.map(function(v){return str(v,100).trim().toLowerCase();}).filter(Boolean).slice(0,100)};
  }
  function channelOf(d, m) {
    return first(object(d.broadcast).id, object(d.broadcast).liveChatId, object(d.broadcaster).id,
      d.broadcasterId,d.channelId,d.channel,d.channelName,m.channel,m.channelId);
  }
  function segments(text, data, message) {
    var parts=data.parts || message.parts;
    if(Array.isArray(parts) && parts.length) {
      var out=parts.slice(0,128).map(function(part) {
        part=object(part);var item={text:first(part.text,part.Text,part.name,part.Name,part.emoji)};
        var url=safeImage(first(part.imageUrl,part.ImageUrl,part.image,part.Image,part.url));
        if(url)item.url=url;return item;
      }).filter(function(p){return p.text||p.url;});
      if(out.length)return out;
    }
    var emotes=data.emotes || message.emotes;
    if(!Array.isArray(emotes))return [{text:text}];
    var ranges=emotes.slice(0,128).map(function(e){e=object(e);return {start:e.startIndex==null?e.StartIndex:e.startIndex,end:e.endIndex==null?e.EndIndex:e.endIndex,url:safeImage(first(e.imageUrl,e.ImageUrl)),name:first(e.name,e.Name)};});
    ranges.sort(function(a,b){return a.start-b.start;});
    var result=[],cursor=0;
    ranges.forEach(function(e){
      if(!Number.isInteger(e.start)||!Number.isInteger(e.end)||e.start<cursor||e.end<e.start||e.end>=text.length||!e.url)return;
      if(e.start>cursor)result.push({text:text.slice(cursor,e.start)});
      result.push({text:text.slice(e.start,e.end+1)||e.name,url:e.url});cursor=e.end+1;
    });
    if(cursor<text.length)result.push({text:text.slice(cursor)});
    return result.length?result:[{text:text}];
  }
  function normalize(payload, now) {
    payload=object(payload);var ev=object(payload.event),platform=str(ev.source).toLowerCase();
    if(platforms.indexOf(platform)===-1)return null;
    var type=str(ev.type),isMessage=type==='ChatMessage'||type==='Message';
    if(!isMessage && !events[type])return null;
    var d=object(payload.data),m=object(d.message),u=object(d.user || m.user || d.sender),red=object(d.redemption);
    var badges=(Array.isArray(u.badges)?u.badges:[]).slice(0,12).map(function(b){return first(object(b).name,b);}).filter(Boolean);
    if(u.isModerator===true||u.isMod===true)badges.push('moderator');
    if(u.isOwner===true||u.isBroadcaster===true)badges.push('broadcaster');
    if(u.isSponsor===true||u.isSubscribed===true||u.subscribed===true)badges.push('subscriber');
    var text=first(d.text,d.message,m.message,m.text,d.content,d.userInput,red.userInput);
    var time=Date.parse(first(d.createdAt,d.publishedAt,payload.timeStamp));
    var reward=object(d.reward || red.reward);
    var detail=!isMessage?first(reward.title,d.rewardName,d.rewardTitle,d.tier,d.currency):'';
    var amount=first(d.amount,d.bits,d.viewers,d.total,d.count);
    var color=first(u.color,m.color,d.color);
    return {platform:platform,channel:channelOf(d,m),id:first(d.messageId,m.messageId,m.msgId,d.msgId,d.eventId,red.id,d.redemptionId),
      kind:isMessage?'message':'event',eventType:events[type]||'',timestamp:Number.isFinite(time)?time:(now==null?Date.now():now),
      userId:first(u.id,m.userId,d.userId),login:first(u.login,m.username,m.userName,d.login,d.userName).toLowerCase(),
      name:first(u.name,u.displayName,m.displayName,d.displayName,d.userName,d.name,d.login)||'Chat',
      avatar:safeImage(first(u.profileImageUrl,u.profilePicture,u.profileImageURL,d.profileImageUrl)),
      color:/^#[0-9a-f]{6}$/i.test(color)?color:'',badges:Array.from(new Set(badges)),
      text:text,segments:segments(text,d,m),detail:detail,amount:amount};
  }
  function matches(entry, opts, query) {
    if(opts.platforms.indexOf(entry.platform)===-1 || (!opts.showEvents&&entry.kind==='event'))return false;
    if(opts.hideCommands&&entry.kind==='message'&&/^\s*[!/]/.test(entry.text))return false;
    if(opts.ignored.indexOf(entry.login.toLowerCase())!==-1||opts.ignored.indexOf(entry.name.toLowerCase())!==-1)return false;
    return !query || (entry.name+' '+entry.login+' '+entry.text+' '+entry.detail).toLowerCase().indexOf(str(query).toLowerCase())!==-1;
  }
  function createStore(options) {
    options=options||{};var config=settings(options),rows=[],seen=new Map(),sequence=0;
    function changed(){if(options.onChange)options.onChange();}
    function configure(raw){config=settings(Object.assign({},config,raw));if(!config.enabled){rows=[];seen.clear();}while(rows.length>config.limit)rows.shift();changed();return config;}
    return {
      configure:configure,
      add:function(payload){
        if(!config.enabled)return false;
        var row=normalize(payload);if(!row)return false;
        var key=row.id?JSON.stringify([row.platform,row.channel,row.kind,row.eventType,row.id]):'';
        if(key&&seen.has(key))return false;
        if(key){seen.set(key,true);while(seen.size>2000)seen.delete(seen.keys().next().value);}
        row.key=++sequence;rows.push(row);while(rows.length>config.limit)rows.shift();changed();return true;
      },
      remove:function(payload){
        if(!config.enabled)return;
        var ev=object(payload.event),d=object(payload.data),platform=str(ev.source).toLowerCase(),m=object(d.message);
        var id=first(d.messageId,d.targetMessageId,d.msgId,m.messageId,m.msgId),channel=channelOf(d,m);
        if(platforms.indexOf(platform)===-1)return;
        if((ev.type==='MessageDeleted'||ev.type==='ChatMessageDeleted'||ev.type==='SharedChatMessageDeleted')&&id)rows=rows.filter(function(r){return !(r.platform===platform&&r.id===id&&(!channel||r.channel===channel));});
        else if(ev.type==='ChatCleared')rows=rows.filter(function(r){return !(r.platform===platform&&(!channel||r.channel===channel));});
        else return;
        changed();
      },
      clear:function(){rows=[];changed();},snapshot:function(){return rows.map(function(r){return Object.assign({},r,{segments:r.segments.map(function(s){return Object.assign({},s);}),badges:r.badges.slice()});});}
    };
  }
  function wantedEvents(available) {
    var baseline={Twitch:['ChatMessage','RewardRedemption','PresentViewers'],YouTube:['Message','PresentViewers'],Kick:['ChatMessage','PresentViewers']};
    available=object(available);var out={};platforms.forEach(function(p){
      var name=p==='youtube'?'YouTube':p==='twitch'?'Twitch':'Kick',source=Object.keys(available).find(function(k){return k.toLowerCase()===p;}),list=available[source];
      if(Array.isArray(list))out[name]=list.filter(function(t){return baseline[name].indexOf(t)===-1 && (!!events[t]||t==='MessageDeleted'||t==='ChatMessageDeleted'||t==='SharedChatMessageDeleted'||t==='ChatCleared');});
    });return out;
  }
  return {settings:settings,normalize:normalize,safeImage:safeImage,matches:matches,createStore:createStore,wantedEvents:wantedEvents};
}));
