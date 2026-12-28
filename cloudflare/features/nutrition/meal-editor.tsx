"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { ArrowLeft, Camera, Pencil, Plus, Search, Trash2, WandSparkles } from "lucide-react";
import { Dialog, displayNumber } from "@/shared/ui";
import { useUnsaved } from "@/shared/unsaved";
import { errorText } from "@/shared/client";
import { shortDate } from "@/shared/dates";
import { mealTypes, type FoodPortions, type MealEntry, type PersonalFood } from "@/features/library/model";
import { useLibrary } from "@/features/library/use-library";
import { foods, matchesFood, maxFoodGrams, scaleNutrition, searchFoods, type Food } from "./foods";
import { FoodPhoto } from "./food-photo";
import { roundNutrition } from "./meal-estimate";
import { commonMealFoods, splitFoodQuery, type RecentMealFood } from "./recent-foods";
import { PortionEditor } from "./portion-editor";
import { portionGrams, portionKey } from "./portions";

const nutrients = [
  { key: "calories", label: "热量", unit: "千卡" },
  { key: "protein", label: "蛋白质", unit: "g" },
  { key: "carbs", label: "碳水", unit: "g" },
  { key: "fat", label: "脂肪", unit: "g" },
] as const;
type Mode = "lookup" | "manual" | "personal" | "photo" | "meal-photo";
type Values = Food["per100g"];

const macroCalories = (values: Partial<Values>) => Math.min(maxFoodGrams * 10,
  Math.round((values.protein ?? 0) * 4 + (values.carbs ?? 0) * 4 + (values.fat ?? 0) * 9));

export function MealEditor({ owner, meal: openedMeal, initial, initialFood, initialGrams, initialQuery = "", coachDate, fromCoach, day, ready = true, preferAll = false,
  personal, recent, savedPortions, close, onLog, onSaveFood, onRemoveFood, onSavePortions, onMealPhoto }: {
  owner: string;
  meal: MealEntry["meal"];
  initial?: MealEntry;
  initialFood?: Food;
  initialGrams?: number;
  initialQuery?: string;
  coachDate?: string;
  fromCoach?: boolean;
  /** Set when the meal goes to another day than today. */
  day?: string;
  /** Whether the person's own foods and portions have been read. */
  ready?: boolean;
  preferAll?: boolean;
  personal: PersonalFood[];
  recent: RecentMealFood[];
  savedPortions: FoodPortions[];
  close: () => void;
  onLog: (entry: MealEntry) => Promise<void>;
  onSaveFood: (food: PersonalFood) => Promise<void>;
  onRemoveFood?: (id: string) => Promise<void>;
  onSavePortions: (item: FoodPortions) => Promise<void>;
  onMealPhoto?: () => void;
}) {
  const myFoods: Food[] = personal.map(({ id, name, per100g }) => ({ id, name, per100g, aliases: [] }));
  const choices = [...myFoods, ...foods];
  const [selected, setSelected] = useState<Food | undefined>(() => initialFood ??
    choices.find((food) => food.id === initial?.foodId && (!initial || matchesFood(initial, food))));
  const [meal, setMeal] = useState(openedMeal);
  const [mode, setMode] = useState<Mode>(() => coachDate ? "meal-photo" : initial && !selected ? "manual" : "lookup");
  const [query, setQuery] = useState(initialQuery);
  const [showAll, setShowAll] = useState(preferAll);
  const [name, setName] = useState(initial?.name ?? "");
  const [amount, setAmount] = useState(() => String(initialGrams ?? initial?.grams ?? ""));
  const [unit, setUnit] = useState("");
  const [values, setValues] = useState<Partial<Values>>(() =>
    initial ? { calories: roundNutrition(initial.calories), protein: roundNutrition(initial.protein),
      carbs: roundNutrition(initial.carbs), fat: roundNutrition(initial.fat) } : {});
  // A one-food template is saved under its own name, which stays when only the amount changes.
  const [savedName, setSavedName] = useState(() => initial && selected ? initial.name : undefined);
  // Corrected numbers are edited by hand but keep their link to the food, for the recent list.
  const [keptFoodId, setKeptFoodId] = useState(() => selected ? undefined : initial?.foodId);
  const [editingFood, setEditingFood] = useState<Food>();
  // One id until the new food is stored, so a second try after a lost answer does not add it twice.
  const [newFoodId, setNewFoodId] = useState(() => crypto.randomUUID());
  // The numbers of a photo estimate belong to its weight. They follow the weight until one is typed over.
  const [photoEstimate, setPhotoEstimate] = useState<{ grams: number; values: Partial<Values>; note?: string }>();
  const [shown, setShown] = useState(12);
  const [removingFood, setRemovingFood] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [reviewingPhoto, setReviewingPhoto] = useState(false);
  const coachHeading = useRef<HTMLHeadingElement>(null);
  // The typed fields as the form opened.
  const typed = (name: string, amount: string, values: Partial<Values>) => JSON.stringify([name.trim(), amount, values]);
  const [opened, setOpened] = useState(() => typed(name, amount, values));
  const { leave, question } = useUnsaved({ busy, close, text: "填写的食物还没有保存，关闭会放弃。",
    changed: () => meal !== openedMeal || (mode === "manual" || mode === "personal") && (reviewingPhoto || typed(name, amount, values) !== opened) });

  useEffect(() => { coachHeading.current?.focus({ preventScroll: true }); }, []);

  const available = savedPortions.find(({ id }) => id === selected?.id)?.portions ?? [...(selected?.portions ?? [])];
  const portion = available.find(({ name }) => portionKey(name) === unit);
  const grams = portionGrams(amount, mode === "lookup" ? portion : undefined);
  const computed = selected && grams !== undefined ? scaleNutrition(selected.per100g, grams) : undefined;
  const { name: foodQuery, grams: queryGrams } = splitFoodQuery(query);
  const searching = Boolean(query.trim());
  const common = commonMealFoods(choices, recent, meal);
  const portions = new Map(common.map(({ food, grams }) => [food.id, grams]));
  const found = searching ? searchFoods(foodQuery, choices) : [];
  const displayed = searching ? found.slice(0, shown).map((food) => ({ food, grams: portions.get(food.id) }))
    : showAll ? common : common.slice(0, 12);
  const choosing = mode === "lookup" && !selected;
  const photo = mode === "photo" || mode === "meal-photo";

  function setManual(next: "manual" | "personal") {
    setMode(next);
    setNewFoodId(crypto.randomUUID());
    setEditingFood(undefined);
    setKeptFoodId(undefined);
    setReviewingPhoto(false);
    setName(foodQuery.slice(0, 100));
    setValues({});
    setAmount(queryGrams ?? "");
    setOpened(typed(foodQuery.slice(0, 100), queryGrams ?? "", {}));
    setPhotoEstimate(undefined);
    setError("");
  }

  function changeWeight(next: string) {
    setAmount(next);
    const weight = Number(next);
    if (!photoEstimate || !(weight > 0) || weight > maxFoodGrams) return;
    setValues((current) => ({ ...current, ...Object.fromEntries(nutrients.flatMap(({ key }) => {
      const value = photoEstimate.values[key];
      return value === undefined ? [] : [[key, Math.round(value * weight / photoEstimate.grams * 10) / 10]];
    })) }));
  }

  function changeNutrient(key: keyof Values, text: string) {
    setValues({ ...values, [key]: text === "" ? undefined : Number(text) });
    if (photoEstimate) setPhotoEstimate({ ...photoEstimate, values: { ...photoEstimate.values, [key]: undefined } });
  }

  function choose(food: Food, lastGrams?: number) {
    setSelected(food);
    setSavedName(undefined);
    setKeptFoodId(undefined);
    setRemovingFood(false);
    setReviewingPhoto(false);
    setUnit("");
    setAmount(queryGrams ?? (lastGrams === undefined ? "" : String(lastGrams)));
    setError("");
  }

  function editFood(food: Food) {
    setEditingFood(food);
    setName(food.name);
    setValues({ ...food.per100g });
    setOpened(typed(food.name, amount, food.per100g));
    setReviewingPhoto(false);
    setError("");
    setMode("personal");
  }

  async function removeFood(food: Food) {
    if (busy || !onRemoveFood) return;
    setBusy(true); setError("");
    try {
      await onRemoveFood(food.id);
      setSelected(undefined); setRemovingFood(false);
    } catch (reason) { setError(errorText(reason)); }
    finally { setBusy(false); }
  }

  function leaveForm() {
    setReviewingPhoto(false); setRemovingFood(false); setPhotoEstimate(undefined); setError("");
    setMode(coachDate ? "meal-photo" : "lookup");
    if (editingFood) { setEditingFood(undefined); return; }
    setSelected(undefined);
  }

  async function save(event: FormEvent) {
    event.preventDefault();
    if (busy || choosing || photo) return;
    // Blank calories follow from the macros, as on the iPhone. A typed 0 stays 0.
    const nutrition = { calories: values.calories ?? macroCalories(values), protein: values.protein ?? 0, carbs: values.carbs ?? 0, fat: values.fat ?? 0 };
    if (mode === "lookup" && (!selected || !computed)) return setError("请输入有效的食物克数。");
    if (mode !== "lookup" && !name.trim()) return setError("请输入食物名称。");
    if (reviewingPhoto && (nutrients.some(({ key }) => values[key] === undefined) || (mode === "manual" && grams === undefined))) {
      return setError("请核对并填写完整的份量和营养数值。");
    }
    setBusy(true);
    setError("");
    try {
      if (mode === "personal") {
        if (myFoods.some((food) => food.id !== (editingFood?.id ?? newFoodId) && food.name.trim().toLowerCase() === name.trim().toLowerCase())) {
          setError("我的食物库里已有这个名称。可以加上品牌或口味来区分。");
          return;
        }
        const food = { kind: "food", id: editingFood?.id ?? newFoodId, name: name.trim(), per100g: nutrition } as const;
        await onSaveFood(food);
        if (editingFood) setSelected({ ...food, aliases: [] });
        else { choose({ ...food, aliases: [] }); setNewFoodId(crypto.randomUUID()); }
        setEditingFood(undefined);
        setMode("lookup");
        return;
      }
      if (mode === "lookup" && selected && computed) {
        await onLog({ type: "meal", meal, name: savedName ?? selected.name, foodId: selected.id, grams, ...computed });
      } else {
        await onLog({ type: "meal", meal, name, ...(keptFoodId ? { foodId: keptFoodId } : {}), ...(grams !== undefined ? { grams } : {}), ...nutrition });
      }
    } catch (reason) {
      setError(errorText(reason));
    } finally {
      setBusy(false);
    }
  }

  const weightInput = (required: boolean) => <label>吃了多少（g）<input type="number" inputMode="decimal" required={required}
    min="0.1" step="any" max={maxFoodGrams} value={amount} onChange={(event) => changeWeight(event.target.value)} placeholder={required ? "例如 40" : "选填"} /></label>;

  // A food logged under the wrong meal moves with its amount and numbers.
  const mealChoice = initial && <label>餐次<select value={meal} onChange={(event) => setMeal(event.target.value as MealEntry["meal"])}>
    {mealTypes.map((type) => <option key={type}>{type}</option>)}</select></label>;

  const form = <form onSubmit={save}>
      <div className="dialog-body feature-stack">
        {photo ? <FoodPhoto owner={owner} fromCoach={fromCoach} onBack={coachDate ? undefined : () => setMode("lookup")}
          onManual={() => setManual(mode === "meal-photo" ? "manual" : "personal")} onMeal={mode === "meal-photo" ? (draft, estimate) => {
          setName(draft.name.slice(0, 96) + "（估算）");
          setAmount(String(draft.grams ?? ""));
          const estimated = { calories: draft.calories, protein: draft.protein, carbs: draft.carbs, fat: draft.fat };
          setValues(estimated);
          setPhotoEstimate(draft.grams ? { grams: draft.grams, values: estimated, note: estimate } : undefined);
          setError("");
          setReviewingPhoto(true);
          setMode("manual");
        } : undefined} onApply={(draft) => {
          setName(draft.name);
          setValues(draft.per100g);
          setPhotoEstimate(undefined);
          setError("");
          setReviewingPhoto(true);
          setNewFoodId(crypto.randomUUID());
          setMode("personal");
        }} /> : choosing ? <>
          <label className="food-search"><Search size={18} aria-hidden="true" /><input type="search" aria-label="搜索食物"
            placeholder="例如 燕麦 60g" value={query} onChange={(event) => { setQuery(event.target.value); setShown(12); }}
            onKeyDown={(event) => {
              // Enter that confirms a word in a Chinese keyboard is not a choice.
              if (event.key !== "Enter" || event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return;
              event.preventDefault();
              if (searching && displayed[0]) choose(displayed[0].food, displayed[0].grams);
            }} /></label>
          <div className="food-list-heading">
            <h3>{searching ? "搜索结果" : showAll ? "食物库" : "常用食物"}</h3>
            {!searching && <button className="text-button" type="button" onClick={() => setShowAll(!showAll)}>{showAll ? "收起" : "查看全部"}</button>}
          </div>
          {displayed.length ? <div className="food-option-grid">{displayed.map(({ food, grams: lastGrams }) =>
            <button key={food.id} className="food-option" type="button" onClick={() => choose(food, lastGrams)}>
              <strong>{food.name}</strong><small>{displayNumber(food.per100g.calories)} 千卡／100 g{lastGrams === undefined ? "" : " · 上次 " + displayNumber(lastGrams) + " g"}</small>
            </button>)}</div> : <p className="empty-copy">未找到这个食物。可以按包装营养标签新增{onMealPhoto ? "，没有包装时可以拍照估算" : ""}。</p>}
          {found.length > displayed.length && <button className="button subtle small" type="button" onClick={() => setShown(shown + 24)}>
            显示更多（还有 {found.length - displayed.length} 种）</button>}
          <div className="food-alternatives">
            {onMealPhoto && <button className="button outline" type="button" onClick={onMealPhoto}><WandSparkles size={16} aria-hidden="true" /> 拍照识别餐食</button>}
            <button className="button outline" type="button" onClick={() => setMode("photo")}><Camera size={16} /> 拍照加常用食物</button>
            <button className="button outline" type="button" onClick={() => setManual("personal")}><Plus size={16} /> 新增自定义食物</button>
            <button className="text-button" type="button" onClick={() => setManual("manual")}>手动记录</button>
          </div>
        </> : <fieldset className="form-fields" disabled={busy}>
          <button type="button" className="text-button food-back"
            onClick={leaveForm}>
            <ArrowLeft size={17} />{editingFood ? "返回" : coachDate ? "返回拍照" : "返回食物库"}</button>
          {mode === "lookup" && selected ? <>
            <div className="food-selected"><div><h3>{savedName ?? selected.name}</h3><small>{displayNumber(selected.per100g.calories)} 千卡／100 g</small></div>
              {selected.source ? <a className="text-button" href={selected.source} target="_blank" rel="noopener noreferrer">数据来源</a> : <small>我的食物</small>}</div>
            {onRemoveFood && personal.some(({ id }) => id === selected.id) && <div className="nutrition-links">{removingFood ? <>
              <small className="muted">删除后不能再搜到，已有的饮食记录不变。</small>
              <button type="button" className="button outline small" onClick={() => setRemovingFood(false)}>取消</button>
              <button type="button" className="button outline small" onClick={() => void removeFood(selected)}>确认删除</button>
            </> : <>
              <button type="button" className="button outline small" onClick={() => editFood(selected)}><Pencil size={15} aria-hidden="true" /> 编辑食物</button>
              <button type="button" className="button outline small" onClick={() => setRemovingFood(true)}><Trash2 size={15} aria-hidden="true" /> 删除食物</button>
            </>}</div>}
            {mealChoice}
            {available.length > 0 && <label>份量单位<select value={portion ? unit : ""} onChange={(event) => {
              const key = event.target.value;
              const next = available.find(({ name }) => portionKey(name) === key);
              setUnit(key);
              setAmount(grams === undefined ? (next ? "1" : "") : String(Math.round(grams / (next?.grams ?? 1) * 1_000) / 1_000));
            }}><option value="">克</option>{available.map((item) => <option key={portionKey(item.name)} value={portionKey(item.name)}>
              {item.name}（每份 {displayNumber(item.grams)} g）
            </option>)}</select></label>}
            {portion ? <><label>吃了几份（每份 {portion.name}）<input type="number" inputMode="decimal" required
              min={0.1 / portion.grams} max={maxFoodGrams / portion.grams} step="any" value={amount} onChange={(event) => setAmount(event.target.value)} /></label>
              <p className="muted" role="status">{grams === undefined ? "份量超出可记录范围" : "折合 " + displayNumber(grams) + " g"}</p></> : weightInput(true)}
            {ready ? <PortionEditor key={selected.id} portions={available} save={async (next) => {
              await onSavePortions({ kind: "food-portions", id: selected.id, portions: next });
              if (portion && !next.some(({ name }) => portionKey(name) === unit)) {
                setUnit(""); setAmount(grams === undefined ? "" : String(grams));
              }
            }} /> : <p className="muted">你的常用份量还没读到，读到后才能修改。</p>}
            <div className="food-preview" aria-label="本份营养" aria-live="polite">
              {nutrients.map(({ key, label, unit }) => <div key={key}><span>{label}</span>
                <strong>{computed ? displayNumber(computed[key]) : "—"} <small>{unit}</small></strong>
              </div>)}
            </div>
          </> : <>
            {reviewingPhoto && <p className="muted" role="status">{mode === "personal" ? "AI 已填入。请按包装核对每 100 克的营养数值。" : "AI 已填入估算。请核对食物、份量和营养后保存。" +
              (photoEstimate ? "改克数时，没有手动改过的营养会按比例换算。" : "")}{photoEstimate?.note && <><br />估算依据：{photoEstimate.note}</>}</p>}
            <label>食物名称<input required maxLength={100} value={name} onChange={(event) => setName(event.target.value)} placeholder={mode === "personal" ? "例如 原味燕麦片（品牌）" : undefined} /></label>
            {mode === "manual" && mealChoice}
            {mode === "manual" && weightInput(reviewingPhoto)}
            <h3>{mode === "personal" ? "每 100 g 营养" : "本份营养"}</h3>
            <div className="field-grid">{nutrients.map(({ key, label, unit }) =>
              <label key={key}>{label}（{unit}）<input type="number" inputMode="decimal" step="any" min={0}
                max={mode === "personal" ? key === "calories" ? 1000 : 100 : key === "calories" ? maxFoodGrams * 10 : 20000}
                required={mode === "personal" || reviewingPhoto}
                value={values[key] ?? ""} onChange={(event) => changeNutrient(key, event.target.value)}
                placeholder={mode !== "manual" ? undefined : key === "calories" ? String(macroCalories(values)) : "0"} /></label>)}</div>
          </>}
        </fieldset>}
        {error && <p className="inline-error" role="alert">{error}</p>}
      </div>
      {!choosing && !photo && <div className="dialog-footer">
        {question || <button className="button primary" disabled={busy || (mode === "lookup" && !computed)}>
          {busy ? "保存中…" : mode === "personal" ? editingFood ? "保存食物" : "保存到食物库" : initial ? "保存修改" : "添加到" + meal}
        </button>}
      </div>}
    </form>;
  if (coachDate) {
    return <section className="card coach-meal-photo" aria-labelledby="coach-meal-title">
      <div className="dialog-heading"><h2 id="coach-meal-title" ref={coachHeading} tabIndex={-1}>拍照识别餐食</h2><span className="muted">{coachDate} · {meal}</span></div>
      {form}
    </section>;
  }
  return <Dialog title={photo ? "拍照加常用食物" : (initial ? "编辑" : "添加") + openedMeal + (day ? " · " + shortDate(day) : "")}
    className="food-dialog" onClose={leave}>{form}</Dialog>;
}

export type CoachMealRequest = { owner: string; id: string; date: string; meal: MealEntry["meal"]; fromCoach?: boolean };

export function CoachMealPhoto({ request: { owner, id, date, meal, fromCoach }, onSaved }: {
  request: CoachMealRequest; onSaved: (entry: MealEntry) => void;
}) {
  const store = useLibrary(true, date);
  const save = (item: PersonalFood | FoodPortions) => store.save(item, undefined, owner);
  const active = useRef(false);
  useEffect(() => {
    active.current = true;
    return () => { active.current = false; };
  }, []);

  return <MealEditor owner={owner} meal={meal} coachDate={date} fromCoach={fromCoach} ready={store.loaded} close={() => { }}
    personal={store.rows.filter((item) => item.kind === "food")} recent={store.recentMeals}
    savedPortions={store.rows.filter((item) => item.kind === "food-portions")} onSaveFood={save} onRemoveFood={(id) => store.remove("food", id)} onSavePortions={save}
    onLog={async (entry) => {
      await store.save({ kind: "nutrition", date, id, entry }, undefined, owner);
      if (active.current) onSaved(entry);
    }} />;
}
