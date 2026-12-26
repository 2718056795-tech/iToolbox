import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const moduleSource = await readFile(new URL('./stepCurves.js', import.meta.url));
const { readStepCurves, readStepDocument, readStepInstances, readStepName, readStepRecord } =
    await import('data:text/javascript;base64,' + moduleSource.toString('base64'));

const step = body => new TextEncoder().encode(`ISO-10303-21;
HEADER;
FILE_DESCRIPTION(('synthetic'),'2;1');
ENDSEC;
DATA;
${body}
ENDSEC;
END-ISO-10303-21;`);

test('uses trimmed line parameters, child length units, both placements, names and curve style', () => {
    const result = readStepCurves(step(String.raw`
#1=CARTESIAN_POINT('',(1.,0.,0.));
#2=DIRECTION('',(0.,1.,0.));
#3=VECTOR('',#2,2.0);
#4=LINE('',#1,#3);
#5=CARTESIAN_POINT('',(1.,3.,0.));
#6=CARTESIAN_POINT('',(1.,9.,0.));
#7=TRIMMED_CURVE('',#4,(#5,PARAMETER_VALUE(1.)),(#6,PARAMETER_VALUE(3.)),.T.,.PARAMETER.);
#8=GEOMETRIC_CURVE_SET('ignored set name',(#7));
#9=(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNIT_ASSIGNED_CONTEXT((#10)) REPRESENTATION_CONTEXT('',''));
#10=(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.CENTI.,.METRE.));
#11=SHAPE_REPRESENTATION('ignored rep name',(#8),#9);
#12=CARTESIAN_POINT('',(100.,200.,300.));
#13=AXIS2_PLACEMENT_3D('',#12,$,#2);
#14=AXIS2_PLACEMENT_3D('',#1,$,$);
#15=(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.));
#16=(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNIT_ASSIGNED_CONTEXT((#15)) REPRESENTATION_CONTEXT('',''));
#17=SHAPE_REPRESENTATION('',(#13),#16);
#18=(REPRESENTATION_RELATIONSHIP('','',#11,#17)
     REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(#19) SHAPE_REPRESENTATION_RELATIONSHIP());
#19=ITEM_DEFINED_TRANSFORMATION('','',#14,#13);
#20=CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(#18,$);
#21=COLOUR_RGB('',0.2,0.5,1.);
#22=CURVE_STYLE('',$,$,#21);
#23=PRESENTATION_STYLE_ASSIGNMENT((#22));
#24=STYLED_ITEM('',(#23),#8);
#25=PRODUCT('','Beam ''A''; \X2\5149\X0\','',());
#26=PRODUCT_DEFINITION_FORMATION('','',#25);
#27=PRODUCT_DEFINITION('','',#26,$);
#28=PRODUCT_DEFINITION_SHAPE('','',#27);
#29=SHAPE_DEFINITION_REPRESENTATION(#28,#11);
/* A second occurrence uses a different world transform. */
#30=CARTESIAN_POINT('',(0.,0.,0.));
#31=AXIS2_PLACEMENT_3D('',#30,$,$);
#32=(REPRESENTATION_RELATIONSHIP('','',#11,#17)
     REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(#33) SHAPE_REPRESENTATION_RELATIONSHIP());
#33=ITEM_DEFINED_TRANSFORMATION('','',#14,#31);
#34=CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(#32,$);
/* This same basis line can also occur within solid topology. */
#35=EDGE_CURVE('',#5,#6,#4,.T.);
#36=ADVANCED_BREP_SHAPE_REPRESENTATION('',(#35),#16);
`));
    assert.equal(result.skipped, 0);
    assert.equal(result.count, 2);
    assert.equal(result.groups.length, 1);
    const [group] = result.groups;
    assert.equal(group.name, "Beam 'A'; 光");
    assert.equal(group.color, 0x3380ff);
    assert.equal(group.curves, 2);
    assert.deepEqual(Array.from(group.positions), [80, 200, 300, 40, 200, 300, 0, 20, 0, 0, 60, 0]);
});

test('discretizes trimmed circles with the angle unit, direction and original color', () => {
    const { groups, count, skipped } = readStepCurves(step(`
#1=CARTESIAN_POINT('',(0.,0.,0.));
#2=AXIS2_PLACEMENT_3D('',#1,$,$);
#3=CIRCLE('',#2,2.);
#4=TRIMMED_CURVE('',#3,(PARAMETER_VALUE(0.)),(PARAMETER_VALUE(-90.)),.F.,.PARAMETER.);
#5=(PLANE_ANGLE_UNIT() NAMED_UNIT(*) SI_UNIT($,.RADIAN.));
#6=PLANE_ANGLE_MEASURE_WITH_UNIT(PLANE_ANGLE_MEASURE(1.7453292519943295E-2),#5);
#7=(CONVERSION_BASED_UNIT('degree',#6) NAMED_UNIT(*) PLANE_ANGLE_UNIT());
#8=(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNIT_ASSIGNED_CONTEXT((#7)) REPRESENTATION_CONTEXT('',''));
#9=GEOMETRICALLY_BOUNDED_WIREFRAME_SHAPE_REPRESENTATION('Reference station',(#4),#8);
#10=COLOUR_RGB('',0.,0.,0.);
#11=CURVE_STYLE('',$,$,#10);
#12=PRESENTATION_STYLE_ASSIGNMENT((#11));
#13=STYLED_ITEM('',(#12),#4);
`));
    assert.equal(skipped, 0);
    assert.equal(count, 18);
    const [group] = groups;
    assert.equal(group.color, 0);
    assert.equal(group.curves, 1);
    assert.deepEqual(Array.from(group.positions.slice(0, 3)), [2, 0, 0]);
    const [x, y, z] = group.positions.slice(-3);
    assert.ok(Math.abs(x) < 1e-10);
    assert.equal(y, -2);
    assert.equal(z, 0);
});

test('places explicit mapped wireframes in the parent, including scale and inch conversion', () => {
    const result = readStepCurves(step(`
#1=CARTESIAN_POINT('',(0.,0.,0.));
#2=CARTESIAN_POINT('',(1.,0.,0.));
#3=POLYLINE('',(#1,#2));
#4=AXIS2_PLACEMENT_3D('',#1,$,$);
#5=(LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.));
#6=LENGTH_MEASURE_WITH_UNIT(LENGTH_MEASURE(25.4),#5);
#7=(CONVERSION_BASED_UNIT('inch',#6) LENGTH_UNIT() NAMED_UNIT(*));
#8=(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNIT_ASSIGNED_CONTEXT((#7)) REPRESENTATION_CONTEXT('',''));
#9=GEOMETRICALLY_BOUNDED_WIREFRAME_SHAPE_REPRESENTATION('Measuring line',(#3),#8);
#10=REPRESENTATION_MAP(#4,#9);
#11=CARTESIAN_POINT('',(2.,3.,4.));
#12=CARTESIAN_TRANSFORMATION_OPERATOR_3D('',$,$,#11,2.,$);
#13=MAPPED_ITEM('',#10,#12);
#14=(GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNIT_ASSIGNED_CONTEXT((#5)) REPRESENTATION_CONTEXT('',''));
#15=SHAPE_REPRESENTATION('',(#13),#14);
`));
    assert.equal(result.skipped, 0);
    assert.equal(result.count, 1);
    assert.deepEqual(Array.from(result.groups[0].positions), [2, 3, 4, Math.fround(52.8), 3, 4]);
});

test('attaches untransformed auxiliary representations to the product occurrence', () => {
    const file = step(`
#1=CARTESIAN_POINT('',(0.,0.,0.));
#2=CARTESIAN_POINT('',(1.,0.,0.));
#3=POLYLINE('',(#1,#2));
#4=AXIS2_PLACEMENT_3D('',#1,$,$);
#5=SHAPE_REPRESENTATION('Child',(#4),$);
#6=GEOMETRICALLY_BOUNDED_WIREFRAME_SHAPE_REPRESENTATION('Auxiliary',(#3),$);
#7=SHAPE_REPRESENTATION_RELATIONSHIP('','',#5,#6);
#8=CARTESIAN_POINT('',(20.,0.,0.));
#9=AXIS2_PLACEMENT_3D('',#8,$,$);
#10=SHAPE_REPRESENTATION('Parent',(#9),$);
#11=(REPRESENTATION_RELATIONSHIP('','',#5,#10) REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(#12) SHAPE_REPRESENTATION_RELATIONSHIP());
#12=ITEM_DEFINED_TRANSFORMATION('','',#4,#9);
#13=CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(#11,$);
#14=SHAPE_REPRESENTATION('Auxiliary alternate',(#3),$);
#15=(REPRESENTATION_RELATIONSHIP('','',#14,#6) SHAPE_REPRESENTATION_RELATIONSHIP());
`);
    const document = readStepDocument(file);
    const { count, skipped, groups } = readStepCurves(file, document);
    assert.equal(count, 1);
    assert.equal(skipped, 0);
    assert.deepEqual(Array.from(groups[0].positions), [20, 0, 0, 21, 0, 0]);
    assert.deepEqual(readStepCurves(file), readStepCurves(file, document));
});

test('reads direct polylines only from a free shape representation and keeps solid-only counts clear', () => {
    const geometry = `
#1=CARTESIAN_POINT('',(0.,0.,0.));
#2=CARTESIAN_POINT('',(1.,1.,0.));
#3=POLYLINE('',(#1,#2));`;
    const generic = readStepCurves(step(geometry + "#4=SHAPE_REPRESENTATION('Free geometry',(#3),$);"));
    assert.equal(generic.count, 1);
    assert.deepEqual(Array.from(generic.groups[0].positions), [0, 0, 0, 1, 1, 0]);
    const body = "#4=ADVANCED_BREP_SHAPE_REPRESENTATION('Body',(#3),$);";
    assert.deepEqual(readStepCurves(step(geometry + body)), { groups: [], count: 0, skipped: 0 });
    const points = Array.from({ length: 200000 }, (_, i) => `#${i + 5}=CARTESIAN_POINT('',(0.,0.,0.));`).join('');
    assert.deepEqual(readStepCurves(step(geometry + body + points)), { groups: [], count: 0, skipped: 0, limited: true });
});

test('handles malformed and unsupported geometry without generating solid outlines', () => {
    const result = readStepCurves(step(`
#1=CARTESIAN_POINT('',(1.,2.,3.));
#2=DIRECTION('',(1.,0.,0.));
#3=VECTOR('',#2,1.0);
#4=LINE('',#1,#3);
#5=GEOMETRIC_CURVE_SET('',(#4,#6));
#6=TRIMMED_CURVE('',#4,(PARAMETER_VALUE(0.)),(#404),.T.,.CARTESIAN.);
#7=EDGE_CURVE('',#1,#1,#4,.T.);
#8=ADVANCED_BREP_SHAPE_REPRESENTATION('',(#7),$);
`));
    assert.deepEqual(result, { groups: [], count: 0, skipped: 2 });
    const solidOnly = readStepCurves(step("#1=ADVANCED_BREP_SHAPE_REPRESENTATION('',(#12),$);"));
    assert.deepEqual(solidOnly, { groups: [], count: 0, skipped: 0 });
    const unsupportedWire = readStepCurves(step(`
#1=B_SPLINE_CURVE_WITH_KNOTS('',2,(),.UNSPECIFIED.,.F.,.F.,(),(),.UNSPECIFIED.);
#2=GEOMETRICALLY_BOUNDED_WIREFRAME_SHAPE_REPRESENTATION('',(#1),$);
`));
    assert.deepEqual(unsupportedWire, { groups: [], count: 0, skipped: 1 });
    assert.deepEqual(readStepCurves(new Uint8Array([0, 1, 2])), { groups: [], count: 0, skipped: 1 });
    assert.deepEqual(readStepCurves(step("#1=GEOMETRIC_CURVE_SET('',()); #1=GEOMETRIC_CURVE_SET('',());")),
        { groups: [], count: 0, skipped: 1 });
});

test('decodes quoted STEP text and complex records without mistaking comments for syntax', () => {
    const body = String.raw`#1=/* ';#*/(REPRESENTATION_ITEM(''';') GEOMETRIC_REPRESENTATION_ITEM());
#2=PRODUCT('','\X4\0001F30D\X0\','',());`;
    const records = readStepInstances(new TextDecoder().decode(step(body)));
    assert.equal(records.size, 2);
    assert.equal(readStepRecord(records.get(1)).get('REPRESENTATION_ITEM')[0], "';");
    assert.equal(readStepName(readStepRecord(records.get(2)).get('PRODUCT')[1]), '🌍');
});
