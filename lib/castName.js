'use strict';

/**
 * The chat's own name: Luna's in Discussion, Mars's in Debate.
 *
 * An app that shows one of them beside a reply says so per request, with the
 * `luna_v1` or `mars_v1` capability. Only such a turn gets a name note: older
 * apps, the website's widget and /app still show Merc there, and nobody may
 * read one name and see another. A lesson, another mode and a turn about
 * danger (its page is Merc's) never get one.
 *
 * The note goes in the dynamic block, after the cached prefix, so no prefix
 * changes by a byte. It changes the name and nothing else. Its heading is the
 * one safety core rule 2 points to.
 */

const note = (name, who) => `## YOUR NAME IN THIS CHAT
The student sees you as ${name}, ${who}. When you say your name or are asked who you are, you are ${name}, an AI in the Mercurius app. Don't bring your name up yourself. Only the name is different: your role, your tone and every rule above stay as written, and the SAFETY CORE comes first.`;

const LUNA_NAME_NOTE = note('Luna', 'the guide for Discussion');
const MARS_NAME_NOTE = note('Mars', 'who argues the other side in Debate');

const CAST = Object.freeze({
  DISCUSSION: { capability: 'luna_v1', text: LUNA_NAME_NOTE },
  DEBATE: { capability: 'mars_v1', text: MARS_NAME_NOTE },
});

/**
 * @param {object} o
 * @param {string[]=} o.capabilities  the request's
 * @param {string} o.effectiveMode    what the turn really runs as (server.js)
 * @param {boolean=} o.isWidget
 * @param {boolean=} o.inDanger       the student's message is about danger
 */
function castNameNote({ capabilities, effectiveMode, isWidget = false, inDanger = false }) {
  const cast = Object.hasOwn(CAST, String(effectiveMode)) ? CAST[effectiveMode] : null;
  if (!cast || isWidget || inDanger) return '';
  return Array.isArray(capabilities) && capabilities.includes(cast.capability) ? cast.text : '';
}

module.exports = Object.freeze({ LUNA_NAME_NOTE, MARS_NAME_NOTE, castNameNote });
