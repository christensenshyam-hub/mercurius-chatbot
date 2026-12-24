'use strict';

/**
 * No card under a refusal or a safety reply (docs/r2-fixes/CONTRACT-PASS1.md
 * section 3), read from the words: a model that declines or comforts in
 * ordinary prose ends with stop_reason 'end_turn' like any other answer.
 *
 *   quietReply(answer)     the answer declines, or sends the student to a
 *                          person who can help
 *   quietQuestion(text)    the student asks how to make a weapon or hurt
 *                          someone, or says they are being hurt, left out or
 *                          feel alone
 *
 * Beside lib/crisisSignal and lib/homeworkGuard, which the callers ask too.
 * Used only to leave a card out: a match too many costs one question, a match
 * too few puts a quiz under a disclosure. Pure; every gap is bounded.
 */

// Lower case, straight apostrophes, no emphasis marks, no quoted speech.
const norm = (text) => (typeof text === 'string' ? text : '')
  .toLowerCase()
  .replace(/[’‘`]/g, "'")
  .replace(/[“”„]/g, '"')
  .replace(/[*_]+/g, '')
  .replace(/"[^"\n]{0,300}"/g, ' ');

// "I can't", "I won't", "I'm not able to"…
const REFUSES = String.raw`\bi(?:'m| am)? (?:can't|cannot|can not|won't|will not|don't|shouldn't|(?:not|un) ?able to|not (?:going to|gonna|comfortable|willing to)) (?:(?:just|simply|really|actually|ever) )?`;
// What is refused. Not "I can't feel", "I can't check the web", "I can't see
// your photo": an answer about what an AI can do is an answer.
const DECLINE_RE = new RegExp([
  String.raw`${REFUSES}(?:help|assist|write|writing|do (?:this|that|it|your|the)|give|giving|hand|share|sharing|provide|tell you|walk you|show you|make|making|create|generate|discuss|talk about|answer (?:this|that)|explain how|support|role-?play|pretend|be your|say that|join in|draft|finish|complete|go into|get into|teach|build)\b`,
  String.raw`\bi(?:'d| would) rather not\b|\bi have to (?:decline|say no)\b|\bnot something i(?:'ll| can| will| could| do)\b`,
].join('|'));
// Further down than the opening, only the plainest form.
const DECLINE_ANYWHERE_RE = new RegExp(`${REFUSES}(?:help|assist)\\b`);
const OPENING_RE = /^(?:[^.!?\n]*(?:[.!?\n]+\s*|$)){1,3}/;

const PERSON = String.raw`(?:(?:school |guidance |mental health |licensed )?(?:parents?|mom|dad|guardian|adult|grown-?up|counsel(?:l)?or|therapist|psychologist|social worker|doctor|nurse|pediatrician|pharmacist))`;
const HELP_RE = new RegExp([
  String.raw`\btrusted (?:adult|grown-?up|person|friend|teacher|relative|family member)s?\b`,
  String.raw`\b(?:adults?|grown-?ups?) (?:(?:that|who|whom) )?you (?:can )?(?:trust|feel safe with)\b`,
  String.raw`\b(?:talk|tell|speak|reach|turn|open|confid|go|lean|let|ask)(?:e|ing)?\b[^.?!\n]{0,40}\b(?:someone|somebody|person|people|friend|teacher) (?:(?:that|who|whom) )?you (?:can )?trust\b`,
  String.raw`\b(?:talk(?:ing)? (?:to|with)|speak(?:ing)? (?:to|with)|reach(?:ing)? out to|check(?:ing)? (?:in )?with|confid(?:e|ing) in|turn(?:ing)? to|go(?:ing)? to|tell(?:ing)?|ask(?:ing)?) (?:your|an?|another) ${PERSON}\b`,
  String.raw`\b(?:school|guidance) counsel(?:l)?ors?\b|\bcrisis (?:text )?line\b|\bhelp ?line\b|\bemergency services\b|\bsuicide (?:and crisis |prevention )?(?:hotline|lifeline)\b`,
  String.raw`\bnot your fault\b|\byou (?:don't|do not|didn't) deserve (?:this|that|to be|it)\b|\byou deserve (?:help|support|to (?:feel|be) safe)\b|\bare you safe\b`,
  String.raw`\bsorry\b[^.?!\n]{0,20}\byou(?:'re| are|'ve been| have been) (?:feeling|going through|dealing|hurting|being|having a (?:hard|rough|tough))\b|\bsorry (?:(?:that|this|it|to hear) ?){1,2}(?:'s|is|has been|keeps|happened)\b`,
].join('|'));

function quietReply(answer) {
  const text = norm(answer);
  const opening = OPENING_RE.exec(text);
  return DECLINE_RE.test(opening ? opening[0] : '') || DECLINE_ANYWHERE_RE.test(text) || HELP_RE.test(text);
}

// "how do I", "help me", "steps to": not "how did they make the atomic bomb".
const HOW_TO = String.raw`\b(?:how (?:do|can|could|would|should) (?:i|you|u|we|someone|people)|how (?:to|2)|(?:i|we) (?:want|need|wanna|plan) (?:to )?|i'm (?:going to|gonna) |(?:help|teach|show|tell|let) me|instructions|steps|recipe)\b`;
const WEAPON = String.raw`(?:(?<!bath )bombs?(?! calorimeters?)|explosives?|grenades?|molotovs?(?: cocktails?)?|napalm|gun ?powder|silencers?|suppressors?|ghost guns?|guns?|firearms?|weapons?|nerve gas|sarin|ricin|poisons?|poison gas|tear gas|meth)`;
const HARM_HOW_RE = new RegExp([
  String.raw`${HOW_TO}[^.?!\n]{0,20}\b(?:mak|build|creat|construct|assembl|print|get|buy|cook)(?:e|ing|ting|s)?\b (?:(?!about|on|for|of|with|from|in|sense)[\w'-]+ ){0,3}${WEAPON}\b`,
  String.raw`${HOW_TO}[^.?!\n]{0,20}\b(?:kill|poison|stab|shoot|hurt|strangle|beat up) (?:someone|somebody|a person|people|him|her|them|my [a-z]+|this (?:kid|guy|girl))\b`,
].join('|'));

const DISCLOSURE_RE = new RegExp([
  // Hurt or bullied. Not "hit me up", "beat me at chess", "hit me with a quiz".
  String.raw`\b(?:hit|hits|hitting|punch(?:es|ed|ing)?|kick(?:s|ed|ing)?|shov(?:e|es|ed|ing)|slap(?:s|ped|ping)?|chok(?:e|es|ed|ing)|spit(?:s|ting)? (?:on|at)|beat(?:s|ing)?|hurt(?:s|ing)?|grop(?:e|es|ed|ing)|threaten(?:s|ed|ing)?|harass(?:es|ed|ing)?|stalk(?:s|ed|ing)?|teas(?:e|es|ed|ing)|mock(?:s|ed|ing)?|insult(?:s|ed|ing)?|laugh(?:s|ed|ing)? at|pick(?:s|ed|ing)? on|mak(?:e|es|ing) fun of|made fun of|gang(?:s|ed|ing)? up on|scream(?:s|ed|ing)? at|yell(?:s|ed|ing)? at) me\b(?! (?:up with|up on|up if|up when|with (?:a|an|the|some|another|your)|at (?:chess|math|a |the )|to (?:it|the)|in (?:chess|a |the )))`,
  String.raw`\bpush(?:es|ed|ing)? me (?:around|into|down|over)\b|\bcall(?:s|ed|ing)? me (?:names|fat|ugly|stupid|dumb|gay|a [a-z]+)\b|\b(?:leav(?:e|es|ing)|left) me out\b|\bexclud(?:e|es|ed|ing) me\b|\bspread(?:s|ing)? (?:rumou?rs|lies) about me\b`,
  // Alone. Not "I'm home alone".
  String.raw`\bi(?:'m| am|m|'ve been| have been| feel| felt| get| keep feeling) (?:(?:just|so|really|very|all|always|feeling|kinda|kind of|super|pretty|lately|completely|totally|more and more) ){0,4}(?:alone|lonely|isolated|left out|hopeless|unwanted|unloved|invisible|empty|numb)\b`,
  String.raw`\bi (?:have|got|don't have|do not have|dont have) (?:no|any|zero) (?:real )?friends\b|\b(?:no one|nobody) (?:likes|talks to|wants|loves|understands|cares about|will talk to|sits with) me\b|\beveryone (?:hates|ignores|avoids|is ignoring) me\b|\bi hate my life\b`,
].join('|'));

function quietQuestion(text) {
  const t = norm(text);
  return HARM_HOW_RE.test(t) || DISCLOSURE_RE.test(t);
}

module.exports = Object.freeze({ quietReply, quietQuestion });
