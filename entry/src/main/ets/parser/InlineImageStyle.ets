import { XmlNode } from './XmlDom';

export interface InlineImageStyle {
  display: string;
  width: number;
  height: number;
  align: string;
}

interface SimpleCssRule {
  tag: string;
  className: string;
  declarations: string;
}

function relativeSize(value: string): number {
  return /^(?:\d+(?:\.\d+)?|\.\d+)(?:r?em)$/.test(value) ? parseFloat(value) : 0;
}

function applyDeclarations(style: InlineImageStyle, raw: string): void {
  const declarations = raw.toLowerCase().split(';');
  for (let i = 0; i < declarations.length; i++) {
    const colon = declarations[i].indexOf(':');
    if (colon < 0) {
      continue;
    }
    const name = declarations[i].substring(0, colon).trim();
    const value = declarations[i].substring(colon + 1).trim();
    if (name === 'display') {
      style.display = value;
    } else if (name === 'width') {
      style.width = relativeSize(value);
    } else if (name === 'height') {
      style.height = relativeSize(value);
    } else if (name === 'vertical-align') {
      style.align = value;
    }
  }
}

// Small, offline subset for image layout only. Match simple tag and class
// selectors; never load URLs, evaluate CSS or apply rules to other UI.
export class InlineImageStyles {
  private rules: SimpleCssRule[] = [];

  add(css: string): void {
    const chunks = css.replace(/\/\*[\s\S]*?\*\//g, '').split('}');
    for (let i = 0; i < chunks.length; i++) {
      const brace = chunks[i].indexOf('{');
      if (brace < 0 || chunks[i].indexOf('{', brace + 1) >= 0) {
        continue;
      }
      const selectors = chunks[i].substring(0, brace).split(',');
      const declarations = chunks[i].substring(brace + 1);
      if (!/(width|height|display|vertical-align)\s*:/i.test(declarations)) {
        continue;
      }
      for (let s = 0; s < selectors.length; s++) {
        const selector = selectors[s].trim().replace(/^@charset\s+[^;]+;\s*/i, '');
        const match = selector.match(/^([a-z][\w-]*)?(?:\.([\w-]+))?$/i);
        if (selector.length > 0 && match !== null && this.rules.length < 2048) {
          this.rules.push({ tag: match[1] || '', className: match[2] || '', declarations: declarations });
        }
      }
    }
  }

  forImage(node: XmlNode): InlineImageStyle {
    const style: InlineImageStyle = { display: '', width: 0, height: 0, align: '' };
    const classes = node.attr('class').split(/\s+/);
    // CSS specificity for the supported selectors: tag < class < tag.class.
    for (let specificity = 1; specificity <= 3; specificity++) {
      for (let i = 0; i < this.rules.length; i++) {
        const rule = this.rules[i];
        const score = (rule.tag.length > 0 ? 1 : 0) + (rule.className.length > 0 ? 2 : 0);
        if (score === specificity && (rule.tag.length === 0 || rule.tag.toLowerCase() === node.local()) &&
          (rule.className.length === 0 || classes.indexOf(rule.className) >= 0)) {
          applyDeclarations(style, rule.declarations);
        }
      }
    }
    applyDeclarations(style, node.attr('style'));
    return style;
  }
}
