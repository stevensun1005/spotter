import { parsePlanMove } from "./move-name";

type Muscles = Record<string, number>;
/** 100 for the muscles a move is done for and 40 for the ones that help, as in the exercise library. */
const work = (main: string, helping = ""): Muscles => Object.fromEntries([
  ...helping.split(" ").filter(Boolean).map((muscle) => [muscle, 40] as const),
  ...main.split(" ").map((muscle) => [muscle, 100] as const),
]);

const press = work("chest", "triceps front-delts");
const closePress = work("triceps", "chest front-delts");
const fly = work("chest", "front-delts");
const overhead = work("front-delts", "triceps chest side-delts");
const rearDelts = work("rear-delts", "trapezius upper-back");
const row = work("lats upper-back", "biceps rear-delts forearm");
const pulldown = work("lats", "biceps rear-delts forearm trapezius");
const curl = work("biceps", "forearm");
const triceps = work("triceps", "forearm");
const overheadTriceps = work("triceps", "front-delts");
const deadlift = work("gluteal hamstring lower-back", "quadriceps adductors calves abs obliques");
const hinge = work("gluteal hamstring", "lower-back quadriceps adductors calves");
const squat = work("quadriceps gluteal adductors", "hamstring calves lower-back abs obliques");
const splitSquat = work("quadriceps", "gluteal hamstring calves");
const lunge = work("gluteal", "quadriceps hamstring calves");
const thrust = work("gluteal", "hamstring quadriceps abs");
const core = work("abs", "hip-flexors");
const plank = work("abs", "front-delts gluteal");

/** The first rule that fits counts, so the narrower names come first. */
const rules: [RegExp, Muscles][] = [
  [/深蹲推举|火箭推|thruster/, work("quadriceps front-delts", "gluteal triceps abs hamstring")],
  [/高翻|\bcleans?\b/, work("gluteal", "quadriceps hamstring trapezius front-delts abs")],
  [/抓举|\bsnatch(?:es)?\b/, work("gluteal", "quadriceps hamstring trapezius front-delts abs")],
  [/(?:壶铃)?(?:摇摆|摆荡|甩摆)|\bswings?\b/, work("gluteal", "hamstring abs")],
  [/农夫(?:行走|走)|farmer/, work("forearm", "trapezius abs gluteal upper-back")],

  [/腕弯举|wrist curl/, work("forearm", "biceps")],
  [/腿弯举|勾腿|腘绳肌弯举|北欧|(?:leg|hamstring) curl|nordic/, work("hamstring", "calves")],
  [/腿屈伸|腿伸展|踢腿机|leg extension/, work("quadriceps")],
  [/弯举|\bcurls?\b/, curl],
  [/提踵|小腿推|calf (?:raise|press)/, work("calves")],
  [/髋外展|外展机|侧卧抬腿|蚌式|hip abduction|clam ?shell/, work("gluteal")],
  [/髋内收|内收机|夹腿|hip adduction/, work("adductors", "gluteal hamstring")],

  [/硬拉.*(?:罗马尼亚|直腿|单腿)|(?:罗马尼亚|直腿|单腿).*硬拉|\brdl\b|(?:romanian|stiff|straight)[ -]?(?:leg )?(?:legged )?deadlift/, hinge],
  [/硬拉|deadlift/, deadlift],
  [/早安|体前屈挺|good ?morning/, work("hamstring", "gluteal lower-back")],
  [/臀推|臀冲|挺髋|[臀髋]部推举|hip thrust/, thrust],
  [/臀桥|glute bridge/, work("gluteal", "hamstring abs lower-back")],
  [/后踢腿|臀部后踢|驴踢|髋伸展|(?:glute|donkey) kick ?back/, work("gluteal", "hamstring lower-back abs")],
  [/山羊挺身|背屈伸|挺身|背部伸展|back extension|hyperextension/, work("lower-back", "gluteal hamstring")],

  [/分腿蹲|保加利亚|split squat|bulgarian/, splitSquat],
  [/箭步|弓步|登阶|上台阶|踏步上|\blunges?\b|step[ -]?ups?\b/, lunge],
  [/腿举|倒蹬|腿推|腿部?推举|蹬腿机|leg press/, work("quadriceps gluteal adductors", "hamstring")],
  [/靠墙(?:静)?蹲|wall sit/, work("quadriceps", "gluteal")],
  [/(?:深|全|前|颈后|高脚杯|酒杯|哈克|箱式|相扑|后)蹲|\bsquats?\b/, squat],

  [/窄(?:距|握).*(?:卧推|推胸|俯卧撑)|三头卧推|close[ -]?grip (?:bench )?press|(?:diamond|钻石).*(?:push|俯卧撑)|钻石俯卧撑/, closePress],
  [/(?:倒立|派克|屈体)俯卧撑|(?:handstand|pike) push/, overhead],
  [/俯卧撑|push[ -]?ups?\b/, work("chest", "triceps front-delts abs")],
  [/(?:俯身|反向|后束|俯卧|后侧?|后三角肌?).*(?:飞鸟|平举)|后三角肌?划船|反向蝴蝶机|(?:rear|reverse).*(?:fly|flye|raise)s?\b/, rearDelts],
  [/面拉|face ?pull/, rearDelts],
  [/飞鸟|夹胸|蝴蝶机|\bpec deck\b|\bfl(?:y|ye|ies|yes)\b|crossover/, fly],
  [/凳上臂屈伸|凳上屈伸|bench dip/, work("triceps", "chest front-delts")],
  [/引体|pull[ -]?ups?\b|chin[ -]?ups?\b/, work("lats", "biceps rear-delts forearm")],
  [/双杠|\bdips?\b/, press],
  [/卧推|推胸|胸推|(?:胸部?|平板|上斜|下斜|仰卧|地板|地面).*推举|(?:bench|chest|incline|decline|floor) press/, press],

  [/过(?:头|顶)(?:臂|三头).*(?:屈伸|伸展)|颈后(?:臂|三头).*(?:屈伸|伸展)|overhead (?:triceps?|extension)|french press/, overheadTriceps],
  [/仰卧(?:臂|三头).*(?:屈伸|伸展)|碎颅|颅骨|skull ?crusher|lying triceps/, overheadTriceps],
  [/直臂.*(?:下压|下拉)|straight[ -]arm pull ?down/, work("lats", "rear-delts biceps")],
  [/三头|(?:绳索|直杆|v杆|臂|拉力器).*下压|臂屈伸|triceps?|push[ -]?down/, triceps],

  [/直立划船|upright row/, work("side-delts", "trapezius biceps")],
  [/侧平举|侧举|lateral raise|side raise/, work("side-delts", "trapezius")],
  [/前平举|front raise/, work("front-delts", "biceps trapezius")],
  [/耸肩|shrug/, work("trapezius", "rear-delts")],
  [/(?:过头|仰卧)?(?:上拉|屈臂上拉)|pull ?over/, work("lats chest", "triceps")],
  [/下拉|pull[ -]?downs?\b/, pulldown],
  [/划船|\brows?\b/, row],
  [/帕洛夫|抗旋转|pallof/, work("abs", "obliques")],
  [/肩外旋|(?:肩|哑铃|绳索|弹力带).*外旋|external rotation/, work("rear-delts", "upper-back")],
  [/推举|推肩|肩推|肩上推|实力举|阿诺德|(?:overhead|shoulder|military|push|arnold) press|\bohp\b/, overhead],

  [/俄罗斯转体|russian twist|(?:侧|侧向|转体|扭转|腹斜肌|自行车)卷腹|伐木|wood ?chop|bicycle crunch/, work("obliques", "abs hip-flexors")],
  [/侧弯|side bend/, work("obliques", "abs")],
  [/侧(?:平板|桥)|side plank/, work("obliques", "abs gluteal front-delts")],
  [/平板支撑|\bplanks?\b/, plank],
  [/健腹轮|腹肌轮|\bab (?:wheel|roll)/, work("abs", "front-delts lats")],
  [/卷腹|仰卧起坐|举腿|抬腿|[抬提]膝|两头起|v ?字起|crunch|(?:sit|v)[ -]?ups?\b|leg raise|死虫|dead ?bug/, core],
];

// These use the same words, but they are not sets for the muscle.
const preparation = /拉伸|肩胛|放松|激活|活动度|松动|绕环|泡沫轴|筋膜|热身|stretch|mobility|foam roll|warm[ -]?up/;

/** Muscles of a move that is known only by the name people use for it, such as 卧推 or 坐姿腿弯举. */
export function commonMoveMuscles(name: string): Muscles {
  const text = parsePlanMove(name).name.normalize("NFKC").toLowerCase();
  if (preparation.test(text)) return {};
  const total: Muscles = {};
  // 深蹲接推举 is both.
  for (const part of text.split(/[接+&]|加(?!重|宽)|\band\b/)) {
    const muscles = rules.find(([pattern]) => pattern.test(part))?.[1] ?? {};
    for (const [muscle, weight] of Object.entries(muscles)) total[muscle] = Math.max(total[muscle] ?? 0, weight);
  }
  return total;
}
