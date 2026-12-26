import assert from 'node:assert/strict';
import test from 'node:test';
import { readStepDocument } from './stepCurves.js';
import { stepOpacities } from './stepAppearance.js';
const file = data => new TextEncoder().encode('ISO-10303-21;HEADER;ENDSEC;DATA;' + data + 'ENDSEC;END-ISO-10303-21;');

const geometry = `
#1=PRODUCT('id_a','Front','',());
#2=PRODUCT_DEFINITION_FORMATION('','',#1);
#3=PRODUCT_DEFINITION('design','',#2,$);
#4=PRODUCT_DEFINITION_SHAPE('','',#3);
#5=SHAPE_DEFINITION_REPRESENTATION(#4,#6);
#6=ADVANCED_BREP_SHAPE_REPRESENTATION('',(#7),$);
#7=MANIFOLD_SOLID_BREP('',#8);
#8=CLOSED_SHELL('',(#9,#14));
#9=ADVANCED_FACE('',(),$,.T.);
#14=ADVANCED_FACE('',(),$,.T.);
#10=PRODUCT('id_b','Rear','',());
#11=PRODUCT_DEFINITION_FORMATION('','',#10);
#12=PRODUCT_DEFINITION('design','',#11,$);
#13=PRODUCT_DEFINITION_SHAPE('','',#12);
#15=SHAPE_DEFINITION_REPRESENTATION(#13,#16);
#16=ADVANCED_BREP_SHAPE_REPRESENTATION('',(#17),$);
#17=MANIFOLD_SOLID_BREP('',#18);
#18=CLOSED_SHELL('',(#19));
#19=ADVANCED_FACE('',(),$,.T.);
#20=NEXT_ASSEMBLY_USAGE_OCCURRENCE('1','Front occurrence','',#40,#3,$);
#21=NEXT_ASSEMBLY_USAGE_OCCURRENCE('2','Rear occurrence','',#40,#12,$);
#40=PRODUCT_DEFINITION('design','',#41,$);
#41=PRODUCT_DEFINITION_FORMATION('','',#42);
#42=PRODUCT('assembly','Assembly','',());
`;

function style(id, target, alpha, side = '.BOTH.') {
    return `
#${id}=STYLED_ITEM('',(#${id + 1}),#${target});
#${id + 1}=PRESENTATION_STYLE_ASSIGNMENT((#${id + 2}));
#${id + 2}=SURFACE_STYLE_USAGE(${side},#${id + 3});
#${id + 3}=SURFACE_SIDE_STYLE('',(#${id + 4}));
#${id + 4}=SURFACE_STYLE_RENDERING_WITH_PROPERTIES(.NORMAL_SHADING.,$,(#${id + 5}));
#${id + 5}=SURFACE_STYLE_TRANSPARENT(${1 - alpha});
`;
}

function read(records, names) {
    return stepOpacities(file(records), names.map(name => ({ name, color: [0.4, 0.4, 0.4] })));
}

test('STEP styles follow owned bodies and occurrence names independently of mesh order or RGB', () => {
    const records = geometry + style(100, 7, 0.25) + style(110, 17, 0.5);
    assert.deepEqual(read(records, ['Rear occurrence', 'Unknown', 'Front']), [0.5, null, 0.25]);
    assert.deepEqual(read(records, ['Front occurrence', 'Rear']), [0.25, 0.5]);
});

test('duplicate mesh labels, ambiguous products and repeated product occurrences are unresolved', () => {
    const records = geometry + style(100, 7, 0.25) + style(110, 17, 0.5);
    assert.deepEqual(read(records, ['Front', 'Front', 'Rear']), [null, null, 0.5]);
    assert.deepEqual(read(records.replace("'id_b','Rear'", "'id_b','Front'"), ['Front']), [null]);
    const second = "#22=NEXT_ASSEMBLY_USAGE_OCCURRENCE('3','Other front','',#40,#3,$);";
    assert.deepEqual(read(records + second, ['Front', 'Front occurrence', 'Other front']), [null, 0.25, 0.25]);
});

test('conflicting face transparency and partial side styling are unresolved', () => {
    const records = geometry + style(100, 7, 0.25);
    assert.deepEqual(read(records + style(110, 9, 0.75), ['Front']), [null]);
    assert.deepEqual(read(geometry + style(110, 9, 0.75), ['Front']), [null]);
    assert.deepEqual(read(geometry + style(110, 9, 0.75) + style(120, 14, 0.75), ['Front']), [0.75]);
    assert.deepEqual(read(geometry + style(100, 7, 0.25, '.POSITIVE.'), ['Front']), [null]);
    assert.deepEqual(read(geometry + style(100, 7, 1), ['Front']), [1]);
});

test('an unrelated malformed style does not erase valid appearance in other parts', () => {
    const records = geometry + style(100, 7, 0.25) + style(110, 17, 0.5) + "#120=STYLED_ITEM('',(#99),#404;";
    const model = file(records);
    assert.deepEqual(read(records, ['Front', 'Rear']), [0.25, 0.5]);
    const document = readStepDocument(model);
    assert.deepEqual(stepOpacities(model, [{ name: 'Front' }, { name: 'Rear' }], document), [0.25, 0.5]);
});
