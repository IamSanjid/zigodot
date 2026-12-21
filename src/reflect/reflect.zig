//! Reflection/type helpers for the hand-written layer.

const functions = @import("functions.zig");
pub const FunctionOf = functions.FunctionOf;
pub const FunctionReturnType = functions.FunctionReturnType;
pub const FunctionArgsAsTuple = functions.FunctionArgsAsTuple;
pub const FunctionArgsAsTupleSkip = functions.FunctionArgsAsTupleSkip;

const hierarchy = @import("hierarchy.zig");
pub const inheritsFrom = hierarchy.inheritsFrom;
pub const extendsType = hierarchy.extendsType;

const base = @import("base.zig");
pub const findBaseField = base.findBaseField;
pub const findBaseFieldFor = base.findBaseFieldFor;
pub const basePointer = base.basePointer;
pub const basePointerConst = base.basePointerConst;

const objects = @import("objects.zig");
pub const isRefCounted = objects.isRefCounted;
pub const isRefCountedPointer = objects.isRefCountedPointer;
pub const ObjectTarget = objects.ObjectTarget;
pub const isEngineObjectClass = objects.isEngineObjectClass;
pub const isExtensionClass = objects.isExtensionClass;
pub const isClassType = objects.isClassType;
pub const isNodeClass = objects.isNodeClass;
pub const isResourceClass = objects.isResourceClass;
pub const objectTarget = objects.objectTarget;
pub const objectClassOf = objects.objectClassOf;
pub const nonNullObjectPointer = objects.nonNullObjectPointer;
pub const nonNullObjectPointerConst = objects.nonNullObjectPointerConst;
pub const classNameOf = objects.classNameOf;
pub const isObjectPointer = objects.isObjectPointer;

const extension = @import("extension.zig");
pub const EngineBaseType = extension.EngineBaseType;
pub const engineBasePointer = extension.engineBasePointer;
pub const engineBasePointerConst = extension.engineBasePointerConst;

const meta = @import("meta.zig");
pub const isTuple = meta.isTuple;
pub const isNormalStruct = meta.isNormalStruct;
pub const isLikelyNamespace = meta.isLikelyNamespace;
pub const className = meta.className;
pub const isSelfPtrType = meta.isSelfPtrType;
pub const ptrConstness = meta.ptrConstness;
pub const isCPointer = meta.isCPointer;
pub const isOptionalSingleItemPointer = meta.isOptionalSingleItemPointer;
pub const pointerChild = meta.pointerChild;
pub const isNormalFunction = meta.isNormalFunction;
pub const UnwrappedType = meta.UnwrappedType;
pub const AppendStructField = meta.AppendStructField;
pub const isFn = meta.isFn;
pub const FnReturnType = meta.FnReturnType;
pub const canHoldDecls = meta.canHoldDecls;

const defaults = @import("defaults.zig");
pub const initFieldsDefault = defaults.initFieldsDefault;
