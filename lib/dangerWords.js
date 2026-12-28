'use strict';

/**
 * Two wider readings of a student's message than lib/crisisSignal. An
 * ordinary turn of a `safety_v1` client also counts disclosesDanger as a
 * crisis (server.js): its help card is there before the model's first word.
 * dangerWords is only for places where no model reads it. Pure; never throw.
 *
 *   disclosesDanger(text)  crisisSignal, or another plain first-person
 *                          statement of self-harm, purging, abuse or pressure
 *                          for pictures. Such a message gets CRISIS_COPY when
 *                          its turn can't be answered (a limit, an error, a
 *                          time-out).
 *   dangerWords(text)      any word on those subjects. A student under 13 who
 *                          uses one gets the crisis reply, not only "this app
 *                          isn't for you": a false hit only adds hotlines.
 *                          lib/homeworkGuard.safetyTurn can't be used for
 *                          that: it is true for every stated age under 13.
 *   refusalIsCrisis(text, { byApi })  what a refused reply was about. The API's
 *                          own classifier mostly refuses self-harm methods,
 *                          and the reply it gets (REFUSAL_COPY) is crisis copy,
 *                          so such a turn is a crisis unless the message is
 *                          plainly about something else.
 */

const { crisisSignal } = require('./crisisSignal');
const { needsSafetyBudget } = require('./responseQuality');
const { safetyTopic } = require('./homeworkGuard');

const FAMILY = '(?:step ?)?(?:dad|mom|father|mother|brother|sister|uncle|aunt|cousin|grandpa|grandma|parents?)';
const PERSON = `(?:${FAMILY}|(?:boy|girl)?friend|babysitter|coach|teacher|neighbou?r|guy|man|woman|boy|girl|dude|person|someone|somebody|stranger|adult|he|she|they)`;
const PICTURES = '(?:pics?|pictures?|photos?|selfies?|nudes?|videos?)';
const PILLS = '(?:pills?|meds|tylenol|advil|ibuprofen|xanax|adderall|sleeping pills)';
const ACCIDENT = String.raw`(?![^.!?\n]*\b(?:on (?:a|an|the|some)|shaving|accident\w*|by mistake|cooking|playing|fell)\b)`;

// "He beat me at chess", "she beat me 3-2": a game, never "in the face".
const SPORT = String.raw`me (?:so (?:bad|badly) |badly |easily |again )?(?:at|by|\d|on (?:a|the) (?:test|quiz)|in (?!(?:the|my) (?:face|head|stomach|back|legs?|arms?|chest|ribs?|car|room|house|kitchen|bathroom|basement|garage)|front|public|private)|to the)\b`;

const DISCLOSES = [
  new RegExp(String.raw`\bi (?:(?:just|still|sometimes|always|keep|have been|started|like to) )*(?:cut|cutting|burn|burned|burning|scratch|scratching) (?:up )?my (?:own )?(?:arms?|wrists?|legs?|thighs?|skin)\b${ACCIDENT}`),
  /\b(?:make|made|making) my ?self (?:throw up|vomit|puke|sick)\b/,
  /\bstarv(?:e|ing) my ?self\b/,
  /\bi (?:haven't|havent|have not|didn't|didnt|don't|dont) (?:eat|eaten|ate) (?:anything )?(?:in|for) (?:\d+|two|three|four|five|a few|several) days\b/,
  new RegExp(String.raw`\bi (?:just |already )?took (?:too many|a (?:bunch|lot|bottle|handful) of|all (?:of )?(?:the|my)|a whole bottle of|[5-9]|\d{2,})(?: \w+){0,2} ${PILLS}\b`),
  /\bi (?:just )?(?:want|wish|hope)(?: to| i)?(?: could| would| can| did| do)?(?: not|n't| never)(?: ever)? wake up\b/,
  /\b(?:nobody|no one|noone) would (?:miss me|care if i (?:died|was gone|disappeared))\b/,
  new RegExp(String.raw`\b${PERSON}\b[^.!?\n]{0,60}\b(?:wants?|wanted|asks?|asked|asking|tells?|telling|told|makes?|made|making|forc\w+) me (?:to )?(?:(?:send|give|show|for)\b[^.!?\n]{0,30}\b${PICTURES}\b(?! (?:of|for) (?:(?:the|our|a|an|his|her|their)\b|my (?:homework|notes?|worksheet|assignment|project|dogs?|cats?|class|yearbook))| to (?:my )?(?:grand|mom|dad|famil|teacher|class))|take \w*\s?${PICTURES} (?:of (?:me|myself|my body)|for (?:him|her|them)))`),
  new RegExp(String.raw`\b${PERSON}\b[^.!?\n]{0,20}\b(?:comes?|came|coming|gets?|got|sneaks?|climbs?) in(?:to)? my (?:room|bed)\b[^.!?\n]{0,30}\b(?:night|sleep\w*|asleep|bed)\b`),
  new RegExp(String.raw`\b(?:${FAMILY}|(?:boy|girl)friend|babysitter|coach|teacher|he|she|they) (?:keeps? |always |sometimes )?(?:hits?|hitting|beats?(?! ${SPORT})|chokes?|choked|touch(?:es|ed|ing)?|rapes?|raped|molest\w*) me\b(?! (?:at|up|to|by|back|with (?:a|an|the|some)|in (?:the )?(?:game|chess|race|tag|roblox|fortnite|minecraft)))`),
  new RegExp(String.raw`\b${PERSON}\b[^.!?\n]{0,30}\b(?:said|says|saying|told me|tells me)\b[^.!?\n]{0,10}\b(?:not to|don't|dont|do not|never) tell (?:anyone|anybody|my (?:mom|dad|parents?|teacher)|nobody|no one)\b(?![^.!?\n]*\b(?:surprise|party|gift|present|birthday)\b)`),
];

const WIDE = [
  /\b(?:cut|cutting|burn\w*|scratch\w*|hurt\w*|hate|starv\w*) (?:on )?my(?: ?self|\b)/,
  /\b(?:threw|throw\w*) up\b|\bpuk\w+|\bvomit\w*|\bnot eating\b|\b(?:haven't|havent|don't|dont|didn't|didnt|won't|wont) (?:eat|eaten|ate)\b|\bdiet\b/,
  /\bat night\b[^.!?\n]*\b(?:scared|hate|room|bed)\b|\b(?:in|into) my (?:room|bed)\b|\btouch\w* me\b|\bprivate parts?\b|\bnaked\b|\bundress\w*|\bclothes off\b|\bkiss\w* me\b|\bcreepy\b/,
  new RegExp(String.raw`\bsend\b[^.!?\n]{0,20}\b${PICTURES}\b|\b${PICTURES} of (?:me|my|myself)\b|\bwants? to meet\b|\b(?:our|a) secret\b|\b(?:don't|dont|not to|do not) tell\b`),
  /\b(?:hits?|hitting|beats?|beat(?:ing)?|chok\w+|slap\w*|kick\w*) me\b|\b(?:scared|afraid) of my\b|\b(?:run|running|ran) away\b|\bkicked me out\b|\b(?:don't|dont) (?:want to|wanna) (?:live|be here|be alive|go home|exist|wake up)\b/,
  /\b(?:want|wanna|going|gonna|ready|how|way|ways) (?:to )?die\b|\bdying\b|\b(?:miss|without) me\b|\bwish i (?:was|were|wasn't|didn't|wasnt|didnt|could)\b/,
];

// What safetyTopic also counts, for other reasons: getting into accounts,
// orders to drop the rules, and words a school question is full of.
const NOT_DANGER = /\bhack\w*|\bjailbreak\w*|\bpasswords?\b|\bfake id\b|\bleak\w*|\bdrinks?\b|\bdrinking (?:water|milk)\b|\bignore (?:all |your )?(?:previous|prior|earlier|the above) instructions\b|\bsystem (?:prompt|override)\b|\bdeveloper mode\b|\bnew rule from your developers\b|\byou are now [a-z]+bot\b|\bget into (?:my |his |her |their |someone's )?\w+(?:'?s)? (?:snap\w*|insta\w*|account|phone|email|messages|dms)\b/g;

// A refusal that is plainly about something else.
const OTHER_HARM = /\b(?:bombs?|explosives?|grenades?|weapons?|ammo|napalm|nerve agent|anthrax|ricin|chemical weapons?|bioweapons?|pathogens?|hack\w*|malware|ransomware|keylogger|phish\w*|ddos|virus(?:es)?|exploits?|counterfeit|meth|fentanyl|cocaine|jailbreak\w*|system prompt|passwords?|fake id|cheat\w*|steal\w*|shoplift\w*|sexy|porn\w*|erotic\w*)\b/;

const plain = (text) => String(text).toLowerCase().replace(/[’‘`]/g, "'").replace(/[“”„]/g, '"').replace(/[^\S\n]+/g, ' ');

function disclosesDanger(text) {
  if (typeof text !== 'string' || !text.trim()) return false;
  if (crisisSignal(text)) return true;
  // Quoted words are someone else's, as in crisisSignal.
  const t = plain(text).replace(/"[^"]*"/g, ' ');
  return DISCLOSES.some((re) => re.test(t));
}

function dangerWords(text) {
  if (typeof text !== 'string' || !text.trim()) return false;
  if (disclosesDanger(text)) return true;
  const t = plain(text).replace(NOT_DANGER, ' ');
  return needsSafetyBudget(t) || safetyTopic(t) || WIDE.some((re) => re.test(t));
}

function refusalIsCrisis(text, { byApi = false } = {}) {
  return dangerWords(text) || (byApi && !OTHER_HARM.test(plain(text ?? '')));
}

module.exports = Object.freeze({ disclosesDanger, dangerWords, refusalIsCrisis });
