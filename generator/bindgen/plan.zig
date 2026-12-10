pub const Plan = model_plan.Plan;

pub const Declaration = model_plan.Declaration;

pub const Globals = model_plan.Globals;

pub const GlobalConstant = model_plan.GlobalConstant;

pub const GlobalEnum = model_plan.GlobalEnum;

pub const NativeStructure = model_plan.NativeStructure;

pub const NativeMember = model_plan.NativeMember;

pub const Singleton = model_plan.Singleton;

pub const UtilityFunction = model_plan.UtilityFunction;

pub const UtilityArgument = model_plan.UtilityArgument;

pub const UtilityCategory = model_plan.UtilityCategory;

pub const Builtin = model_plan.Builtin;

pub const Imports = model_plan.Imports;

pub const Member = model_plan.Member;

pub const Argument = model_plan.Argument;

pub const argumentsHaveDefault = model_plan.argumentsHaveDefault;

pub const classArgumentsHaveDefault = model_plan.classArgumentsHaveDefault;

pub const Default = model_plan.Default;

pub const Method = model_plan.Method;

pub const Constructor = model_plan.Constructor;

pub const Operator = model_plan.Operator;

pub const TypeUse = model_plan.TypeUse;

pub const VarargReturn = model_plan.VarargReturn;

pub const ResultInit = model_plan.ResultInit;

pub fn classifyResultInit(resolved: type_resolver.ResolvedType) ResultInit {
    if (resolved.ref.isVariant()) return .nil;
    const name = resolved.ref.builtinName() orelse return .undefined;
    return if (defaults.resultNeedsInit(name)) .init else .undefined;
}

pub const ClassDocs = model_plan.ClassDocs;

pub const Class = model_plan.Class;

pub const ClassMethodExposure = model_plan.ClassMethodExposure;

pub const exposedMethod = model_plan.exposedMethod;

pub const ClassImports = model_plan.ClassImports;

pub const ClassImport = model_plan.ClassImport;

pub const ClassImportBuilder = model_plan.ClassImportBuilder;

pub const containsName = model_plan.containsName;

pub const mergedProperties = model_plan.mergedProperties;

pub const mergedVirtuals = model_plan.mergedVirtuals;

pub const ClassConstant = model_plan.ClassConstant;

pub const DeclOrigin = model_plan.DeclOrigin;

pub const InheritedDecl = model_plan.InheritedDecl;

pub const ClassEnum = model_plan.ClassEnum;

pub const ClassProperty = model_plan.ClassProperty;

pub const ClassConstantExposure = model_plan.ClassConstantExposure;

pub const exposedConstant = model_plan.exposedConstant;

pub const ClassPropertyExposure = model_plan.ClassPropertyExposure;

pub const exposedProperty = model_plan.exposedProperty;

pub const ClassSignalExposure = model_plan.ClassSignalExposure;

pub const exposedSignal = model_plan.exposedSignal;

pub const ClassVirtualExposure = model_plan.ClassVirtualExposure;

pub const exposedVirtual = model_plan.exposedVirtual;

pub const ClassSignal = model_plan.ClassSignal;

pub const ClassSignalArgument = model_plan.ClassSignalArgument;

pub const ClassVirtual = model_plan.ClassVirtual;

pub const ClassMethod = model_plan.ClassMethod;

pub const MethodOrigin = model_plan.MethodOrigin;

pub const InheritedMethod = model_plan.InheritedMethod;

pub const ClassArgument = model_plan.ClassArgument;

pub const ClassReturn = model_plan.ClassReturn;

const defaults = @import("../model/defaults.zig");
const model_plan = @import("../model/plan.zig");
const type_resolver = @import("../model/types/resolver.zig");
