//! `text_enum!`: an enum stored as `TEXT` (a `CHECK` lists its values) and sent as a JSON string. One declaration gives
//! serde, sqlx (read and written as text), its schema in the API description (`utoipa`), `as_str`, `parse`, and
//! comparison with a `&str`, so code written for the string keeps compiling.
//!
//! Reading never fails: a value the binary does not know (a release rolled back after a migration that added one, or
//! a value added to the `CHECK` but not here) is logged and read as the variant named after `else`. One unknown row
//! then shows as that variant instead of failing the whole request (a 500 on every history or sync that holds it). The
//! fallback is chosen per enum to grant nothing: `member`, `private`, `personal`… Only reading from the database
//! (sqlx, and serde on the JSON its functions build) falls back; `parse` still says `None`.

#[macro_export]
macro_rules! text_enum {
    ($(#[doc = $doc:literal])* $vis:vis enum $name:ident { $($(#[$vmeta:meta])* $variant:ident = $text:literal),+ $(,)? } else $fallback:ident) => {
        $(#[doc = $doc])*
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, serde::Serialize)]
        $vis enum $name {
            $($(#[$vmeta])* #[serde(rename = $text)] $variant),+
        }

        impl<'de> serde::Deserialize<'de> for $name {
            fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
                let text = <std::borrow::Cow<'de, str> as serde::Deserialize>::deserialize(deserializer)?;
                Ok($name::parse_or_fallback(&text))
            }
        }

        // Written out rather than derived: utoipa does not read a `rename` coming from a macro argument, and would
        // describe the variants' Rust names. The values are the very strings serde uses.
        impl utoipa::PartialSchema for $name {
            fn schema() -> utoipa::openapi::RefOr<utoipa::openapi::schema::Schema> {
                let doc: &[&str] = &[$($doc),*];
                let description = doc.iter().map(|line| line.trim()).collect::<Vec<_>>().join(" ");
                utoipa::openapi::ObjectBuilder::new()
                    .schema_type(utoipa::openapi::schema::Type::String)
                    .enum_values(Some([$($text),+]))
                    .description((!description.is_empty()).then_some(description))
                    .into()
            }
        }

        impl utoipa::ToSchema for $name {
            fn name() -> std::borrow::Cow<'static, str> {
                std::borrow::Cow::Borrowed(stringify!($name))
            }
        }

        impl $name {
            pub const ALL: &'static [$name] = &[$($name::$variant),+];

            pub const fn as_str(self) -> &'static str {
                match self {
                    $($name::$variant => $text),+
                }
            }

            pub fn parse(text: &str) -> Option<Self> {
                match text {
                    $($text => Some($name::$variant),)+
                    _ => None,
                }
            }

            /// What reading a stored value gives: the variant, or the fallback (logged) for a value this binary does
            /// not know.
            pub fn parse_or_fallback(text: &str) -> Self {
                $name::parse(text).unwrap_or_else(|| {
                    tracing::warn!(value = text, fallback = $name::$fallback.as_str(), "unknown {} value", stringify!($name));
                    $name::$fallback
                })
            }
        }

        impl std::fmt::Display for $name {
            fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str(self.as_str())
            }
        }

        impl PartialEq<&str> for $name {
            fn eq(&self, other: &&str) -> bool {
                self.as_str() == *other
            }
        }

        impl PartialEq<str> for $name {
            fn eq(&self, other: &str) -> bool {
                self.as_str() == other
            }
        }

        impl PartialEq<$name> for &str {
            fn eq(&self, other: &$name) -> bool {
                *self == other.as_str()
            }
        }

        impl sqlx::Type<sqlx::Postgres> for $name {
            fn type_info() -> sqlx::postgres::PgTypeInfo {
                <&str as sqlx::Type<sqlx::Postgres>>::type_info()
            }

            fn compatible(ty: &sqlx::postgres::PgTypeInfo) -> bool {
                <&str as sqlx::Type<sqlx::Postgres>>::compatible(ty)
            }
        }

        impl<'r> sqlx::Decode<'r, sqlx::Postgres> for $name {
            fn decode(value: sqlx::postgres::PgValueRef<'r>) -> Result<Self, sqlx::error::BoxDynError> {
                let text = <&str as sqlx::Decode<sqlx::Postgres>>::decode(value)?;
                Ok($name::parse_or_fallback(text))
            }
        }

        impl sqlx::Encode<'_, sqlx::Postgres> for $name {
            fn encode_by_ref(&self, buf: &mut sqlx::postgres::PgArgumentBuffer) -> Result<sqlx::encode::IsNull, sqlx::error::BoxDynError> {
                <&str as sqlx::Encode<sqlx::Postgres>>::encode_by_ref(&self.as_str(), buf)
            }
        }

        impl sqlx::postgres::PgHasArrayType for $name {
            fn array_type_info() -> sqlx::postgres::PgTypeInfo {
                <&str as sqlx::postgres::PgHasArrayType>::array_type_info()
            }
        }
    };
}

#[cfg(test)]
mod tests {
    crate::text_enum! {
        enum Sample { One = "one", Two = "two" } else Two
    }

    #[test]
    fn text_round_trip() {
        assert_eq!(Sample::parse("two"), Some(Sample::Two));
        assert_eq!(Sample::parse("three"), None);
        assert_eq!(Sample::One.as_str(), "one");
        assert_eq!(serde_json::to_string(&Sample::Two).unwrap(), "\"two\"");
        assert_eq!(serde_json::from_str::<Sample>("\"one\"").unwrap(), Sample::One);
        assert!(Sample::One == "one");
        assert_eq!(Sample::ALL, [Sample::One, Sample::Two]);
    }

    /// A value this binary does not know is read as the fallback, never as an error.
    #[test]
    fn an_unknown_value_reads_as_the_fallback() {
        assert_eq!(Sample::parse_or_fallback("three"), Sample::Two);
        assert_eq!(Sample::parse_or_fallback("one"), Sample::One);
        assert_eq!(serde_json::from_str::<Sample>("\"three\"").unwrap(), Sample::Two);
        assert!(serde_json::from_str::<Sample>("3").is_err(), "not a string: still an error");
    }

    /// The schema lists the strings serde writes, not the Rust names.
    #[test]
    fn schema_lists_the_texts() {
        let schema = serde_json::to_value(<Sample as utoipa::PartialSchema>::schema()).unwrap();
        assert_eq!(schema["enum"], serde_json::json!(["one", "two"]));
        assert_eq!(<Sample as utoipa::ToSchema>::name(), "Sample");
    }
}
